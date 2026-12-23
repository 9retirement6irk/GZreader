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
- **Quiz me**: first which cards (all, missed last time, missed more than
  once) and how many (10, 20, 50 or all, picked at random), as the fork's
  setup (`Deck.quizSetup`); then those cards in a random order. A card you miss comes round
  once more. The end shows how many you got right the first time, how long
  it took, last time's score and each card you missed (your answer, the
  right one, its note), with **Quiz the N I missed**, **Quiz again** and
  **Save to the deck**: the result as a private comment on the note, in the
  fork's own format (`Deck.resultMarkdown`; queued like any change, sent when
  Memos can be reached). A quiz on some of the cards is saved too, but
  only quizzes on the whole deck are compared (last time, best, the line).
- **Your scores**: the deck reads your results back from its comments (kept
  on the Kindle too): the last quiz, how many and the best, a line of your
  recent scores; the setup offers the cards you missed in them.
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

--- A multiple-choice answer, as the fork reads one (flashcards.ts readChoices): only task list
--- items (`- [x] right`, `- [ ] wrong`), at least one ticked and one not. → the right answers
--- and the wrong ones (lists), or nil (an ordinary answer). Pure.
function Deck.readChoices(answer)
    local right, wrong, lines = {}, {}, 0
    for l in (tostring(answer or "") .. "\n"):gmatch("([^\n]*)\n") do
        if l:match("%S") then
            lines = lines + 1
            local mark, text = l:match("^%s*[%-%*%+]%s+%[([ xX])%]%s+(.-)%s*$")
            if not mark or text == "" then return nil end
            if mark == " " then wrong[#wrong + 1] = text else right[#right + 1] = text end
        end
    end
    if lines < 2 or #right == 0 or #wrong == 0 then return nil end
    return right, wrong
end

--- A card { q, a, note, kind, choices, answers } from a question and the whole of its answer:
--- its note taken out (Deck.splitAnswer), and a multiple-choice answer's wrong answers in
--- `choices` (offered without asking the AI) and, with several right ones, all of them in
--- `answers` (`a` lists them for reading). Pure.
function Deck.card(q, whole)
    local a, note, kind = Deck.splitAnswer(whole)
    local c = { q = q, a = a, note = note ~= "" and note or nil, kind = kind }
    local right, wrong = Deck.readChoices(a)
    if right then
        c.a, c.choices = table.concat(right, ", "), wrong
        if #right > 1 then c.answers = right end
    end
    return c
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
            if q ~= "" and a ~= "" then
                local c = Deck.card(q, a)
                c.from, c.to, c.body = i, math.min(stop, #lines), { i + 2, stop - 1 } -- (its lines, for editing)
                cards[#cards + 1] = c
            else keep(i, stop) end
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
                if trim(q) ~= "" and a ~= "" then
                    local c = Deck.card(trim(q), a)
                    c.from, c.to, c.qa = i, j - 1, a
                    cards[#cards + 1] = c
                else keep(i, j - 1) end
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

---------------------------------------------------------------- editing a deck (pure)
-- As the fork's editor (web/src/components/Flashcards/editor/cardModel.ts): a card is edited
-- as its question, its answer or the answers to choose from (each right or not), and a note;
-- it's written back as the folded section GZreader writes, a multiple-choice answer as a task
-- list (`- [x] right`, `- [ ] wrong`) and the note as a callout.

local function lineList(content)
    local lines = {}
    for l in (tostring(content or ""):gsub("\r\n", "\n") .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = l end
    if lines[#lines] == "" and not tostring(content or ""):match("\n$") then lines[#lines] = nil end
    return lines
end

--- Card `index` of note `content` as the editor edits it: { question, answer, options
--- ({ text, right } or nil: not multiple choice), note, kind }, or nil. Pure.
function Deck.editable(content, index)
    local c = Deck.split(content).cards[index]
    if not c then return nil end
    local whole
    if c.body then
        local lines = lineList(content)
        local body = {}
        for k = c.body[1], c.body[2] do body[#body + 1] = lines[k] end
        whole = table.concat(body, "\n")
    else
        whole = c.qa
    end
    local answer, note, kind = Deck.splitAnswer(whole)
    local options, all = {}, true
    for l in (answer .. "\n"):gmatch("([^\n]*)\n") do
        if l:match("%S") then
            local mark, text = l:match("^%s*[%-%*%+]%s+%[([ xX])%](.*)$")
            if not mark then all = false break end
            options[#options + 1] = { text = trim(text), right = mark ~= " " }
        end
    end
    local mc = all and #options > 0
    return { question = c.q, answer = mc and "" or answer, options = mc and options or nil, note = note, kind = kind or "note" }
end

--- An empty card (`question`: a multiple-choice question with a right answer and two wrong ones to fill in). Pure.
function Deck.emptyCard(question)
    return { question = "", answer = "", note = "", kind = "note",
        options = question and { { text = "", right = true }, { text = "", right = false }, { text = "", right = false } } or nil }
end

Deck._lines = lineList

local function escape(t) return (tostring(t):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")) end
local function flat(t) return trim((tostring(t or ""):gsub("%s+", " "))) end

--- A card as the Markdown GZreader (and the fork's editor) writes: a folded section, any
--- choices as a task list, the note as a callout. Empty choices are left out. Pure.
function Deck.cardMarkdown(ec)
    local out = { "<details>", "<summary>" .. escape(flat(ec.question)) .. "</summary>", "" }
    if ec.options then
        for _i, o in ipairs(ec.options) do
            if flat(o.text) ~= "" then out[#out + 1] = "- [" .. (o.right and "x" or " ") .. "] " .. flat(o.text) end
        end
        out[#out + 1] = ""
    elseif trim(ec.answer) ~= "" then
        out[#out + 1] = trim(ec.answer)
        out[#out + 1] = ""
    end
    if trim(ec.note or "") ~= "" then
        out[#out + 1] = "> [!" .. string.upper(ec.kind or "note") .. "]"
        for l in (trim(ec.note) .. "\n"):gmatch("([^\n]*)\n") do out[#out + 1] = l ~= "" and ("> " .. l) or ">" end
        out[#out + 1] = ""
    end
    out[#out + 1] = "</details>"
    return table.concat(out, "\n")
end

--- Is the card ready to save? (A question, and an answer: some text, or at least one right
--- and one wrong choice with words.) → true, or false and why. Pure.
function Deck.cardReady(ec)
    if flat(ec.question) == "" then return false, _("Write the question first.") end
    if ec.options then
        local r, w = 0, 0
        for _i, o in ipairs(ec.options) do
            if flat(o.text) ~= "" then if o.right then r = r + 1 else w = w + 1 end end
        end
        if r == 0 then return false, _("Mark at least one answer as right.") end
        if w == 0 then return false, _("Add at least one wrong answer.") end
    elseif trim(ec.answer) == "" then
        return false, _("Write the answer first.")
    end
    return true
end

--- Note `content` with card `index` replaced by Markdown `md` (nil: the card removed, with a
--- blank line after it). Pure.
function Deck.replaceCard(content, index, md)
    local c = Deck.split(content).cards[index]
    if not c then return content end
    local lines = lineList(content)
    local out = {}
    for k = 1, c.from - 1 do out[#out + 1] = lines[k] end
    if md then for l in (md .. "\n"):gmatch("([^\n]*)\n") do out[#out + 1] = l end end
    local after = c.to + 1
    if not md and lines[after] and not lines[after]:match("%S") then after = after + 1 end
    for k = after, #lines do out[#out + 1] = lines[k] end
    return table.concat(out, "\n")
end

--- Note `content` with Markdown `md` (a card) put after card `index` (nil or 0: after the last
--- card, or at the end), a blank line around it. Pure.
function Deck.insertCard(content, index, md)
    local cards = Deck.split(content).cards
    local lines = lineList(content)
    local at = #lines
    if index and index > 0 and cards[index] then at = cards[index].to
    elseif #cards > 0 then at = cards[#cards].to end
    local out = {}
    for k = 1, at do out[#out + 1] = lines[k] end
    if #out > 0 and out[#out]:match("%S") then out[#out + 1] = "" end
    for l in (md .. "\n"):gmatch("([^\n]*)\n") do out[#out + 1] = l end
    if lines[at + 1] and lines[at + 1]:match("%S") then out[#out + 1] = "" end
    for k = at + 1, #lines do out[#out + 1] = lines[k] end
    return table.concat(out, "\n")
end

local HEADER = "^%s*%*%*Flashcards:%s*(.-)%*%*%s*(.-)%s*$"

--- The deck's heading as GZreader writes it (`**Flashcards: Title** · Part`): its title and
--- part, or nil. Pure.
function Deck.header(content)
    for _i, l in ipairs(lineList(content)) do
        local title, rest = l:match(HEADER)
        if title then return { title = trim(title), subtitle = trim((rest:gsub("^\u{00B7}%s*", ""))) } end
    end
    return nil
end

--- Note `content` with its heading set to `title` and `subtitle` (put after the #flashcards
--- tag's line when it had none). Pure.
function Deck.setHeader(content, title, subtitle)
    local line = "**Flashcards: " .. (flat(title) ~= "" and flat(title) or "\u{2026}") .. "**"
        .. (flat(subtitle) ~= "" and (" \u{00B7} " .. flat(subtitle)) or "")
    local lines = lineList(content)
    for k, l in ipairs(lines) do
        if l:match(HEADER) then lines[k] = line; return table.concat(lines, "\n") end
    end
    local at = 0
    for k, l in ipairs(lines) do
        if (" " .. l):lower():find("[%s%(]#flashcards") then at = k break end
    end
    table.insert(lines, at + 1, line)
    if at == 0 then table.insert(lines, 1, "#flashcards") end
    return table.concat(lines, "\n")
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
        -- (a multiple-choice card's own wrong answers, else the AI's)
        for _j, w in ipairs(c.choices or by[c.q .. "\0" .. c.a] or {}) do
            if trim(w) ~= "" and trim(w) ~= c.a then wrong[#wrong + 1] = trim(w) end
        end
        if #wrong > 0 and not c.choices then any = true end
        out[i] = { q = c.q, a = c.a, note = c.note, kind = c.kind, wrong = wrong, answers = c.answers, own = c.choices ~= nil }
    end
    return out, any
end

--- Does every card have its own answers to choose from (nothing to ask the fork's AI)? Pure.
function Deck.allOwnChoices(cards)
    for _i, c in ipairs(cards) do if not c.choices then return false end end
    return #cards > 0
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
            local all = {}
            for _i, r in ipairs(Quiz.rights(c)) do all[#all + 1] = r end
            for _i, w in ipairs(c.wrong) do all[#all + 1] = w end
            options = Quiz.shuffled(all, random)
        end
        turns[#turns + 1] = { card = c, id = id, options = options }
    end
    return { queue = Quiz.shuffled(turns, random), at = 1, total = #cards, right = 0, asked = {},
        choices = false, picked = nil, revealed = false, missed = {}, started = os.time() }
end

--- A card's right answers: every one of a question with several, else its one answer. Pure.
function Quiz.rights(c)
    if c.answers and #c.answers > 1 then return c.answers end
    return { c.a }
end

--- Does this turn ask for several right answers (tick them all, then Check)?
function Quiz.several(t) return t ~= nil and #t.options > 0 and #Quiz.rights(t.card) > 1 end

local function isRight(c, option)
    for _i, r in ipairs(Quiz.rights(c)) do if r == option then return true end end
    return false
end
Quiz.isRight = isRight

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
        s.missed[#s.missed + 1] = { q = c.q, a = c.a, note = c.note, kind = c.kind, picked = picked, card = c, num = s.at }
    end
    if s.on_mark then s.on_mark(t.card, knew, first) end
end

--- Answer `i` of a multiple-choice card picked: true when it's the right one.
function Quiz.pick(s, i)
    local t = Quiz.turn(s)
    if not t or s.picked or not t.options[i] then return nil end
    if Quiz.several(t) then return Quiz.toggle(s, i) end
    s.picked = i
    local right = isRight(t.card, t.options[i])
    Quiz.mark(s, right, t.options[i])
    return right
end

--- A question with several right answers: answer `i` ticked or unticked (nil: nothing done).
function Quiz.toggle(s, i)
    local t = Quiz.turn(s)
    if not t or s.picked or not t.options[i] then return nil end
    s.ticked = s.ticked or {}
    s.ticked[i] = not s.ticked[i] or nil
    return "ticked"
end

--- Several right answers, checked: right only when exactly those are ticked. → right, or nil
--- (nothing ticked yet).
function Quiz.check(s)
    local t = Quiz.turn(s)
    if not t or s.picked or not next(s.ticked or {}) then return nil end
    local chosen, ok = {}, true
    local n = 0
    for i, o in ipairs(t.options) do
        if s.ticked[i] then
            chosen[#chosen + 1] = o
            n = n + 1
            if not isRight(t.card, o) then ok = false end
        end
    end
    if n ~= #Quiz.rights(t.card) then ok = false end
    s.picked = -1 -- (answered: the ticks stay as they were)
    Quiz.mark(s, ok, table.concat(chosen, ", "))
    return ok
end

function Quiz.reveal(s) s.revealed = true end

--- On to the next card (the end: how long it took, kept).
function Quiz.next(s, now)
    s.at, s.picked, s.revealed, s.marked, s.ticked = s.at + 1, nil, false, nil, nil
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

--- A mark made on the quiz's paper with the pen (or a finger): which answer it's on. `pts`:
--- the way it went ({ { x, y }, … }); `zones`: the answers' rows ({ x, y, w, h }, buttons
--- left out); `row`: a ruled row's height. A loop round an answer or a scribble in its
--- bubble: the middle of the mark's box says which answer. A mark much taller than the
--- answer (more than MARK_SLACK rows over it) or wider than the paper's row is none.
--- → the zone, or nil. Pure.
Deck.MARK_SLACK = 2
--- A swipe longer than this many rows isn't a mark (QuizScreen:onSwipePaper).
Deck.MARK_SWIPE = 4
function Deck.markedZone(pts, zones, row)
    if type(pts) ~= "table" or #pts < 2 then return nil end
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    for _i, p in ipairs(pts) do
        x0, x1 = math.min(x0, p[1]), math.max(x1, p[1])
        y0, y1 = math.min(y0, p[2]), math.max(y1, p[2])
    end
    local cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    for _i, z in ipairs(zones or {}) do
        if not z.button and cx >= z.x and cx < z.x + z.w and cy >= z.y and cy < z.y + z.h then
            if (y1 - y0) > z.h + Deck.MARK_SLACK * (row or z.h) then return nil end
            return z
        end
    end
    return nil
end

--- Where a swipe went, for Deck.markedZone: the pen's quick loop or dash is told to the
--- screen as a swipe (where it began, which way, how far), not as the way it went. Pure.
function Deck.swipePoints(pos, direction, distance)
    if not pos then return nil end
    local d = tonumber(distance) or 0
    local dx = (direction or ""):find("east") and 1 or ((direction or ""):find("west") and -1 or 0)
    local dy = (direction or ""):find("south") and 1 or ((direction or ""):find("north") and -1 or 0)
    if dx ~= 0 and dy ~= 0 then d = d * 0.7071 end
    return { { pos.x, pos.y }, { pos.x + dx * d, pos.y + dy * d } }
end

--- The red pen corrects the paper a stroke at a time: a wrong pick crossed out first (one
--- stroke of the ✗, then the other), then the loop drawn round the right answer.
--- MARK_FRAMES: how many pictures of it, with something crossed out and without; MARK_GAP:
--- seconds between them.
Deck.MARK_FRAMES = { crossed = 4, right = 3 }
Deck.MARK_GAP = 0.12

--- How much of red-pen mark `mark` ("x" or "circle") is drawn at `t` (0 to 1) of the
--- correcting, 0 to 1. `crossed`: something on the paper is crossed out (the ✗ takes the
--- first half, the loop the second). nil `t`: all of it. Pure.
function Deck.markPart(mark, t, crossed)
    if not t then return 1 end
    t = math.max(0, math.min(1, t))
    if not crossed then return t end
    if mark == "x" then return math.min(1, t * 2) end
    return math.max(0, t * 2 - 1)
end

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

--- The results on the whole deck (`size` cards): what the line of scores and the best count,
--- as the fork (a quiz on some of the cards is the last quiz, but isn't compared). All of
--- them when `size` isn't given. Pure.
function Deck.wholeResults(results, size)
    if not size then return results end
    local out = {}
    for _i, r in ipairs(results) do if r.total == size then out[#out + 1] = r end end
    return out
end

--- The questions missed in your newest result (the fork's lastMissed). Pure.
function Deck.lastMissed(results)
    local out, seen = {}, {}
    for _i, q in ipairs((results[1] or {}).missed or {}) do
        if not seen[q] then seen[q] = true; out[#out + 1] = q end
    end
    return out
end

--- What the quiz's setup offers (the fork's PR #61): { all, last, often }, each the deck's
--- cards: every one, the ones missed in your last saved quiz, the ones missed in two of
--- your last five. Pure.
function Deck.quizPools(cards, results)
    results = results or {}
    local five = {}
    for k = 1, math.min(5, #results) do five[k] = results[k] end
    return { all = cards, last = Quiz.only(cards, Deck.lastMissed(results)), often = Quiz.only(cards, Deck.oftenMissed(five, 2)) }
end

Deck.QUIZ_COUNTS = { 10, 20, 50 }

--- The counts offered for a pool of `n` cards: 10, 20 and 50 when fewer than `n`, then 0 (all). Pure.
function Deck.quizCounts(n)
    local out = {}
    for _i, c in ipairs(Deck.QUIZ_COUNTS) do if c < n then out[#out + 1] = c end end
    out[#out + 1] = 0
    return out
end

--- The setup's first choice: the cards last chosen when there are some, else all; 20 of a
--- pool of more than 20, else all of them. Pure.
function Deck.quizDefault(pools, last)
    local source = last and last.source and #(pools[last.source] or {}) > 0 and last.source or "all"
    local count = last and last.count
    if count == nil then count = #pools[source] > 20 and 20 or 0 end
    return { source = source, count = count }
end

--- `count` cards of `pool` (0 or more than it has: all), picked at random (`random`, as
--- math.random), in the deck's order. Pure.
function Deck.pickCards(pool, count, random)
    if count == 0 or count >= #pool then return pool end
    random = random or math.random
    local idx = {}
    for i = 1, #pool do idx[i] = i end
    for i = #idx, 2, -1 do
        local j = math.floor(random() * i) + 1
        if j > i then j = i end
        idx[i], idx[j] = idx[j], idx[i]
    end
    local chosen = {}
    for k = 1, count do chosen[idx[k]] = true end
    local out = {}
    for i, c in ipairs(pool) do if chosen[i] then out[#out + 1] = c end end
    return out
end

--- The deck's history line: "Last quiz 46 of 59 · Nov 29" and "5 quizzes · best 92%" (`size`:
--- the deck's cards; only quizzes on all of them are counted for the best). Pure.
function Deck.history(results, size)
    if #results == 0 then return nil end
    local last, best = results[1], 0
    local whole = Deck.wholeResults(results, size)
    if #whole > 0 then results = whole end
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
--- `deck`: the deck's every card, when `cards` are some of them (only theirs are asked for;
--- ones kept for the whole deck serve).
function Deck.choices(plugin, m, cards, done, deck)
    local plain = Deck.withChoices(cards, nil)
    -- (every card multiple choice of its own: nothing to ask)
    if Deck.allOwnChoices(cards) then return done(plain, nil, "own") end
    local some = deck ~= nil and #cards < #deck
    local kept = Deck.keptChoices(m.name, deck or cards)
    if kept then return done((Deck.withChoices(cards, kept)), nil, "kept") end
    local store = plugin and plugin.store and plugin.store.memos
    local Memos = require("gzreader_memos")
    local client = type(store) == "table" and Memos:new(store) or nil
    if not (m.name and client and client:isConnected()) or client:lacks("flashcards") then return done(plain, nil) end
    local Net = require("gzreader_net")
    if Net.usb or (not Net.connected() and Net.mode() == "off") then return done(plain, nil) end
    Net.run(function()
        local questions
        if some then
            questions = {}
            for _i, c in ipairs(cards) do if not c.choices then questions[#questions + 1] = c.q end end
        end
        require("gzreader_async").run(client, function(c) return c:flashcardChoices(m.name, questions) end, function(made, why)
            if type(made) == "table" then
                local with, any = Deck.withChoices(cards, made)
                -- (kept for the whole deck only: some cards' would stand in for the others')
                if any and not some then Deck.keepChoices(m.name, cards, made) end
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

--- How this score compares with the last one, in the teacher's words (nil: no last one).
function Deck.comment(s, previous)
    if not previous or (previous.total or 0) == 0 or s.total == 0 then return nil end
    local now, before = s.right / s.total, previous.right / previous.total
    if now > before + 1e-9 then return _("Better than last time!") end
    if now < before - 1e-9 then return _("Keep at it!") end
    return _("Same as last time.")
end

---------------------------------------------------------------- on the Notes board

--- The deck's name: the note's first line of words (no #tags, no marks), or nil. Pure.
function Deck.name(d)
    for _i, l in ipairs(Deck.restLines(d.rest)) do
        local t = trim(l)
        if t ~= "" then return t end
    end
    return nil
end

--- What a deck's sticky note on the Notes board says, in place of its Markdown (which
--- showed <details> and <summary>): its name, how many cards (and your last quiz, from
--- `results`), then its questions, one a line. `skip`: questions left out (the first, on
--- the little card above it). Pure.
function Deck.stickyText(d, results, skip, questions_only)
    local out = {}
    local n = #d.cards
    if not questions_only then
        local name = Deck.name(d)
        if name then out[#out + 1] = name end
        local count = n == 1 and _("1 card") or T(_("%1 cards"), n)
        local last = results and results[1]
        if last then count = count .. " \u{00B7} " .. T(_("last quiz %1 of %2"), last.right, last.total) end
        out[#out + 1] = count
    end
    for i = (skip or 0) + 1, n do out[#out + 1] = "\u{2022} " .. oneLine(Deck.plain(d.cards[i].q)) end
    return table.concat(out, "\n")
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
-- The quiz's exam paper (QuizScreen:paper): a ruled row's height and the red margin line's
-- place from the paper's left (scaled).
Deck.PAPER = { row = 36, margin = 40 }
--- The points kept of a mark on the paper (QuizScreen:onPanPaper).
Deck.PATH_MAX = 400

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
        local off, r = W.S(o.small and 4 or 7), W.S(o.small and 6 or 10)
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
        self[1]:paintTo(bb, x + math.floor((cw - z.w) / 2), y + (o.top and W.S(o.small and 6 or 20) or math.floor((ch - z.h) / 2)))
        -- the rules over the paper: blue every K.rule under the red line, then the red line
        if not o.plain and o.small then
            ruleOver(bb, x + W.S(4), x + cw - W.S(5), y, { o.red_at or W.S(K.red_at) }, math.max(1, W.S(2)),
                colour and W.GC.ink(K.red) or W.Blitbuffer.Color8(K.red_grey))
        elseif not o.plain then
            local inset = math.max(W.S(4), math.floor(r / 2))
            local x0, x1 = x + inset, x + cw - inset - 1
            local red_at, step = o.red_at or W.S(K.red_at), W.S(o.small and 20 or K.rule)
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

    --- What the buttons under the deck do: Quiz me (and the cards you keep missing), or the
    --- actions given.
    function DeckScreen:actionList()
        if self.actions then return self.actions end
        -- (the cards you missed are chosen in the quiz's setup, as the fork's)
        return { { text = _("Quiz me"), fn = function() self:onQuiz() end, primary = true } }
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
        local line1, line2 = Deck.history(self.results, #self.deck.cards)
        local whole = Deck.wholeResults(self.results, #self.deck.cards)
        if line1 then
            bottom[#bottom + 1] = W.VerticalSpan:new{ width = W.S(10) }
            local words = W.VerticalGroup:new{ align = "left",
                W.TextWidget:new{ text = line1, face = W.Font:getFace("NotoSans-Bold.ttf", 15), max_width = inner - W.S(140) },
                W.TextWidget:new{ text = line2, face = W.Font:getFace("cfont", 14), fgcolor = W.Blitbuffer.COLOR_DARK_GRAY, max_width = inner - W.S(140) } }
            local row = W.HorizontalGroup:new{ align = "center" }
            if #whole > 1 then
                row[#row + 1] = scoreLine(W, whole, math.max(words:getSize().h, W.S(32)))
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
            local function go(chosen)
                local size = #view.deck.cards
                local whole = Deck.wholeResults(view.results, size)
                Deck.startQuiz(view.plugin, view.memo, view.deck.cards, { only = chosen,
                    previous = (not chosen or #chosen == size) and whole[1] or nil,
                    on_saved = function() view.results = Deck.keptResults(view.memo.name); if not view.closed then view:refresh() end end })
            end
            if only then return go(only) end
            Deck.quizSetup(self.deck.cards, self.results, go)
        else
            Deck.quiz(only or self.deck.cards, { deck_name = self.bar_title, on_mark = self.on_mark, on_done = self.on_done, save_to = self.save_to })
        end
        return true
    end

    --- The note changed (a card edited, added, deleted; the heading): saved as any edit of a
    --- note is (queued, sent to Memos), and the deck shown again, at card `index`.
    function DeckScreen:saveContent(content, index)
        local Notes = require("gzreader_notes")
        self.memo.content = content
        Notes.saveContent(self.plugin, self.memo)
        local n = #Deck.split(content).cards
        Log.info("flashcards: a deck edited,", n, "cards")
        if index then self.index = index end
        self.flipped = false
        if not self.closed then self:refresh() end
    end

    local NV = function() return require("gzreader_notes")._NoteView end
    --- Edit: the deck edited in line, as in the fork's editor (gzreader_deckedit.lua), from
    --- card `first` (the heading: 0; default the card shown); Text there: the note editor.
    function DeckScreen:onEdit(first)
        if not self.memo then return true end
        if self.memo.archived then return NV().onEdit(self) end
        require("gzreader_deckedit").show(self.memo, {
            first = first or self.index,
            on_save = function(content) self:saveContent(content) end,
            on_text = function(content)
                if content then self:saveContent(content) end
                NV().onEdit(self)
            end,
        })
        return true
    end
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
        if m and not m.archived then
            -- editing in line (the fork's editor's): from this card, or from the deck's heading
            rows[#rows + 1] = { { text = _("Edit this card"), align = "left", callback = run(function() self:onEdit(self.index) end) } }
            rows[#rows + 1] = { { text = _("Deck's name and tags"), align = "left", callback = run(function() self:onEdit(0) end) } }
        end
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

--- A little stack of index cards for a deck's sticky note (Notes board, compact view):
--- "59 CARDS · LAST 8/12" over the red line, the deck's name under it. `w` x `h`. Only the
--- red line at this size (blue rules would cross the words).
function Deck.miniCard(d, w, h, results)
    local W = widgets()
    local n = #d.cards
    local tw = w - W.S(24)
    local label = n == 1 and _("1 CARD") or T(_("%1 CARDS"), n)
    local last = results and results[1]
    if last then label = label .. " \u{00B7} " .. T(_("LAST %1/%2"), last.right, last.total) end
    local cap = W.TextWidget:new{ text = label, face = W.Font:getFace("smallinfofont", 12), bold = true,
        fgcolor = W.Blitbuffer.COLOR_DARK_GRAY, max_width = tw }
    local cap_h = cap:getSize().h
    -- (the red line right under the label; the first question in the room under it)
    local room = h - W.S(6) - cap_h - W.S(10) - W.S(8) - (n > 1 and W.S(4) or 0)
    -- (on it: the deck's name, as written on a card that heads a pack; else its first question)
    local q = fitText(W, { text = Deck.name(d) or Deck.plain(d.cards[1].q), face = W.Font:getFace("NotoSans-Bold.ttf", 15), width = tw,
        alignment = "center" }, math.max(W.S(16), room))
    local inside = W.VerticalGroup:new{ align = "center", cap, W.VerticalSpan:new{ width = W.S(10) },
        W.CenterContainer:new{ dimen = W.Geom:new{ w = tw, h = math.max(q:getSize().h, room) }, q } }
    return cardWidget(W, w, h, inside, { stack = n > 1, top = true, small = true, red_at = W.S(6) + cap_h + W.S(4) })
end

---------------------------------------------------------------- the card editor
-- A card edited as a card, as the fork's editor does (not as Markdown): a list of its parts,
-- each opened to type it; a choice of a multiple-choice question marked right or wrong, or
-- removed; a wrong answer added; a flashcard made a question and back. Save writes it as the
-- folded section GZreader writes (Deck.cardMarkdown).

--- Ask for words: InputDialog titled `title`, `text` in it, done(new text) on Save.
function Deck.ask(title, text, done, o)
    o = o or {}
    local UIManager = widgets().UIManager
    local InputDialog = require("ui/widget/inputdialog")
    local d
    d = InputDialog:new{ title = title, input = text or "", description = o.description, allow_newline = o.multiline,
        buttons = { { { text = _("Cancel"), id = "close", callback = function()
                UIManager:close(d)
                if o.on_cancel then o.on_cancel() end
            end },
            { text = _("Save"), is_enter_default = not o.multiline, callback = function()
                local t = d:getInputText()
                UIManager:close(d)
                done(t)
            end } } } }
    UIManager:show(d)
    d:onShowKeyboard()
    return d
end

local function short(t, n)
    t = flat(t)
    if t == "" then return nil end
    return #t > (n or 40) and (t:sub(1, n or 40):gsub("[\128-\191]*$", "") .. "\u{2026}") or t
end

--- Edit card `ec` (Deck.editable or Deck.emptyCard). o: title, on_save(ec), on_delete (offered
--- when given), on_cancel. Shows the card's parts as a list again after each change.
function Deck.editCard(ec, o)
    o = o or {}
    local UIManager = widgets().UIManager
    local Notes = require("gzreader_notes")
    local dialog
    local function again() UIManager:scheduleIn(0.05, function() Deck.editCard(ec, o) end) end
    local function run(fn) return function() UIManager:close(dialog); fn() end end
    local rows = {}
    rows[#rows + 1] = { { text = T(_("Question: %1"), short(ec.question) or _("(write it)")), align = "left", callback = run(function()
        Deck.ask(_("Question"), ec.question, function(t) ec.question = t; again() end)
    end) } }
    if ec.options then
        for i, opt in ipairs(ec.options) do
            local mark = opt.right and "\u{2713} " or "\u{2717} "
            rows[#rows + 1] = { { text = mark .. (short(opt.text) or _("(write it)")), align = "left", callback = run(function()
                local sub
                local srows = {
                    { { text = _("Change the words"), align = "left", callback = function()
                        UIManager:close(sub)
                        Deck.ask(opt.right and _("A right answer") or _("A wrong answer"), opt.text, function(t) opt.text = t; again() end)
                    end } },
                    { { text = opt.right and _("Mark it wrong") or _("Mark it right"), align = "left", callback = function()
                        UIManager:close(sub); opt.right = not opt.right; again()
                    end } },
                }
                if #ec.options > 2 then
                    srows[#srows + 1] = { { text = _("Remove it"), align = "left", callback = function()
                        UIManager:close(sub); table.remove(ec.options, i); again()
                    end } }
                end
                srows[#srows + 1] = { { text = _("Back"), align = "left", callback = function() UIManager:close(sub); again() end } }
                sub = Notes.keyedDialog(short(opt.text, 60) or _("Answer"), srows)
            end) } }
        end
        rows[#rows + 1] = { { text = "+ " .. _("Add a wrong answer"), align = "left", callback = run(function()
            Deck.ask(_("A wrong answer"), "", function(t)
                if flat(t) ~= "" then ec.options[#ec.options + 1] = { text = t, right = false } end
                again()
            end)
        end) } }
    else
        rows[#rows + 1] = { { text = T(_("Answer: %1"), short(ec.answer) or _("(write it)")), align = "left", callback = run(function()
            Deck.ask(_("Answer"), ec.answer, function(t) ec.answer = t; again() end, { multiline = true })
        end) } }
    end
    rows[#rows + 1] = { { text = T(_("Note: %1"), short(ec.note) or _("(optional: why it's right)")), align = "left", callback = run(function()
        Deck.ask(_("Why it's right"), ec.note, function(t) ec.note = t; again() end, { multiline = true })
    end) } }
    if trim(ec.note or "") ~= "" then
        rows[#rows + 1] = { { text = T(_("Note's kind: %1"), Deck.NOTE_NAMES[ec.kind or "note"] or ec.kind), align = "left", callback = run(function()
            local kinds = { "note", "tip", "important", "warning", "caution" }
            local k = 1
            for i, x in ipairs(kinds) do if x == (ec.kind or "note") then k = i end end
            ec.kind = kinds[k % #kinds + 1]
            again()
        end) } }
    end
    rows[#rows + 1] = { { text = ec.options and _("Make it a flashcard (one answer)") or _("Make it a multiple-choice question"), align = "left",
        callback = run(function()
            if ec.options then
                local rights = {}
                for _i, op in ipairs(ec.options) do if op.right and flat(op.text) ~= "" then rights[#rights + 1] = flat(op.text) end end
                ec.answer, ec.options = table.concat(rights, ", "), nil
            else
                ec.options = { { text = flat(ec.answer), right = true }, { text = "", right = false }, { text = "", right = false } }
                ec.answer = ""
            end
            again()
        end) } }
    if o.on_delete then
        rows[#rows + 1] = { { text = _("Delete this card…"), align = "left", callback = run(function()
            UIManager:show(require("ui/widget/confirmbox"):new{ text = _("Delete this card from the deck?"), ok_text = _("Delete"),
                ok_callback = function() o.on_delete() end, cancel_callback = again })
        end) } }
    end
    rows[#rows + 1] = {
        { text = _("Cancel"), callback = run(function() if o.on_cancel then o.on_cancel() end end) },
        { text = _("Save"), callback = function()
            local ok, why = Deck.cardReady(ec)
            if not ok then
                UIManager:show(require("ui/widget/infomessage"):new{ text = why, timeout = 3 })
                return
            end
            UIManager:close(dialog)
            o.on_save(ec)
        end },
    }
    dialog = Notes.keyedDialog(o.title or (ec.options and _("Multiple-choice question") or _("Flashcard")), rows)
    return dialog
end

--- The Markdown the "/" menu's flashcard items put in a note (`text`, the note so far):
--- `item` "flashcard", "question" or "deck"; `card`, the card made; `title`, a deck's name.
--- The #flashcards tag comes first when the note has none (as the fork's editor). Pure.
function Deck.menuMarkdown(item, text, card, title)
    local out = {}
    if not (" " .. tostring(text or "")):lower():find("[%s%(]#flashcards") then out[#out + 1] = "#flashcards" end
    if item == "deck" then out[#out + 1] = "**Flashcards: " .. (flat(title) ~= "" and flat(title) or _("New deck")) .. "**" end
    if #out > 0 then out[#out + 1] = "" end
    out[#out + 1] = Deck.cardMarkdown(card)
    return table.concat(out, "\n")
end

--- The "/" menu's Flashcard, Multiple-choice question or Flashcard deck: the card made in the
--- card editor (a deck asked its name first), then done(Markdown), or done(nil) when stopped.
function Deck.makeForMenu(item, text, done)
    local function card(title)
        Deck.editCard(Deck.emptyCard(item == "question"), {
            title = item == "question" and _("New multiple-choice question") or _("New flashcard"),
            on_save = function(c) done(Deck.menuMarkdown(item, text, c, title)) end,
            on_cancel = function() done(nil) end,
        })
    end
    if item == "deck" then
        return Deck.ask(_("Deck's name"), "", function(t) card(t) end, { on_cancel = function() done(nil) end })
    end
    return card()
end

--- The quiz's first step (the fork's PR #61): which cards (all, missed last time, missed more
--- than once) and how many (10, 20, 50 or all, picked at random), then Start quiz (N):
--- on_start(the cards chosen). `last`: what was chosen before (kept for the next quiz).
function Deck.quizSetup(cards, results, on_start, last)
    local UIManager = widgets().UIManager
    local Notes = require("gzreader_notes")
    local pools = Deck.quizPools(cards, results)
    local pick = Deck.quizDefault(pools, last or Deck.last_setup)
    local dialog
    local function again() UIManager:close(dialog); Deck.quizSetup(cards, results, on_start, pick) end
    local function mark(on) return on and "\u{25C9}  " or "\u{25CB}  " end
    local rows = {}
    local sources = {
        { id = "all", label = T(_("All cards (%1)"), #pools.all) },
        { id = "last", label = T(_("Missed last time (%1)"), #pools.last) },
        { id = "often", label = T(_("Missed more than once (%1)"), #pools.often) },
    }
    for _i, src in ipairs(sources) do
        local n = #pools[src.id]
        rows[#rows + 1] = { { text = mark(pick.source == src.id) .. src.label, align = "left", enabled = n > 0, callback = function()
            if pick.source == src.id then return end
            pick = { source = src.id, count = #pools[src.id] > 20 and 20 or 0 }
            again()
        end } }
    end
    local pool = pools[pick.source]
    local counts = Deck.quizCounts(#pool)
    if #counts > 1 then
        local row = {}
        for _i, c in ipairs(counts) do
            local on = (pick.count == c) or (c == 0 and (pick.count == 0 or pick.count >= #pool))
            row[#row + 1] = { text = (on and "\u{25C9} " or "") .. (c == 0 and T(_("All %1"), #pool) or tostring(c)), callback = function()
                if pick.count == c then return end
                pick.count = c
                again()
            end }
        end
        rows[#rows + 1] = row
    end
    local size = (pick.count > 0 and pick.count < #pool) and pick.count or #pool
    rows[#rows + 1] = { { text = T(_("Start quiz (%1)"), size), callback = function()
        UIManager:close(dialog)
        Deck.last_setup = { source = pick.source, count = pick.count }
        Log.info("flashcards: a quiz of", size, "of", #cards, "cards (" .. pick.source .. ")")
        on_start(Deck.pickCards(pool, pick.count))
    end } }
    local title = _("Quiz me")
    if #(results or {}) == 0 then title = title .. "\n" .. _("Save a quiz to the deck to quiz on the cards you missed.") end
    dialog = Notes.keyedDialog(title, rows)
    return dialog
end

--- Open note `m` (a deck, `d` from Deck.of) as a deck of cards.
function Deck.show(plugin, m, d)
    local Screen = deckScreen()
    Log.info("notes: a flashcard deck opened,", #d.cards, "cards")
    local v = Screen:new{ plugin = plugin, memo = m, deck = d, _gz_private_note = true }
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
        if W.Touch.on() then
            self.ges_events = {
                TapPaper = { W.GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
                SwipePaper = { W.GestureRange:new{ ges = "swipe", range = function() return self.dimen end } },
                -- (the pen's loop round an answer, or its bubble filled in: Deck.markedZone)
                PanPaper = { W.GestureRange:new{ ges = "pan", range = function() return self.dimen end } },
                HoldPanPaper = { W.GestureRange:new{ ges = "hold_pan", range = function() return self.dimen end } },
                PanReleasePaper = { W.GestureRange:new{ ges = "pan_release", range = function() return self.dimen end } },
                HoldReleasePaper = { W.GestureRange:new{ ges = "hold_release", range = function() return self.dimen end } },
            }
        end
        self:start(self.cards)
    end

    function QuizScreen:start(cards)
        self.asked = cards
        self.state = Quiz.new(cards)
        self.state.on_mark = self.on_mark
        self.focus, self.saved, self.reported, self.end_from = nil, false, false, 0
        self:build()
    end

    function QuizScreen:bar(sw, title)
        local NoteBar = require("gzreader_notebar")
        return NoteBar.build{ width = sw, height = NoteBar.height(), title = title, hint = self.deck_name,
            back = W.Touch.on() and function() self:onClose() end or nil, back_icon = "close",
            note = not W.Touch.on() and _("Back: stop") or nil,
            tap = function(w, fn) return tappable(W, w, fn) end }
    end

    ---------------------------------------------------------------- the exam paper
    -- The quiz is a sheet of ruled paper on a clipboard (the owner's choice, B on the canvas
    -- "Flashcard quiz: skeuomorphic options"): the deck's name at the top, each card a
    -- numbered question with its answers as bubbles to fill in, a red pen's ✗ over a wrong
    -- pick and a circle round the right answer, the card's note written in red; at the end the
    -- grade circled at the top and the corrections down the page. Every line of writing sits
    -- on a ruled line (rows of Deck.PAPER.row). One painted widget: taps go by `self.zones`.

    --- The paper's place on a screen sw x sh under a bar bar_h tall: its rows and margins.
    function QuizScreen:geometry(sw, sh, bar_h)
        local P = Deck.PAPER
        local g = { R = W.S(P.row) }
        g.board_x, g.board_y = W.S(14), bar_h + W.S(20)
        g.board_w, g.board_h = sw - 2 * g.board_x, sh - g.board_y - W.S(14)
        g.x, g.y = g.board_x + W.S(12), g.board_y + W.S(30)
        g.w, g.h = g.board_w - 2 * W.S(12), g.board_h - W.S(30) - W.S(12)
        g.margin = W.S(P.margin) -- (the red line, from the paper's left)
        g.cx = g.x + g.margin + W.S(14) -- (where writing starts)
        g.cw = g.x + g.w - W.S(16) - g.cx
        g.bh = math.floor(g.R * 1.25) -- (a button)
        return g
    end

    function QuizScreen:faces()
        local function hand(size)
            local ok, face = pcall(function() return require("gzreader_drawask").face({ fontFamily = "Caveat" }, size) end)
            return ok and face or W.Font:getFace("cfont", size)
        end
        return { title = W.Font:getFace("NotoSans-Bold.ttf", 17), small = W.Font:getFace("cfont", 14),
            label = W.Font:getFace("NotoSans-Bold.ttf", 13), q = W.Font:getFace("NotoSans-Bold.ttf", 23),
            num = W.Font:getFace("NotoSans-Bold.ttf", 19), opt = W.Font:getFace("cfont", 20), optb = W.Font:getFace("NotoSans-Bold.ttf", 20),
            line = W.Font:getFace("cfont", 16), lineb = W.Font:getFace("NotoSans-Bold.ttf", 16),
            hand = hand(27), handsm = hand(23), grade = hand(44), btn = W.Font:getFace("NotoSans-Bold.ttf", 16) }
    end

    --- `text` in lines at most `width` wide (words kept whole where they fit), at most `max`
    --- lines (the last cut with "…").
    local function wrap(face, text, width, bold, max)
        local RT = require("ui/rendertext")
        local function wide(str) return RT:sizeUtf8Text(0, 100000, face, str, true, bold).x end
        local lines, cur = {}, ""
        for word in tostring(text):gsub("\n", " "):gmatch("%S+") do
            local try = cur == "" and word or (cur .. " " .. word)
            if wide(try) <= width or cur == "" then cur = try else lines[#lines + 1] = cur; cur = word end
        end
        if cur ~= "" then lines[#lines + 1] = cur end
        if max and #lines > max then
            local keep = {}
            for k = 1, max do keep[k] = lines[k] end
            keep[max] = keep[max] .. " " .. table.concat(lines, " ", max + 1)
            lines = keep
        end
        for k, l in ipairs(lines) do
            if wide(l) > width then
                -- (one word, or the last line, too wide: cut it)
                local t = l
                while #t > 1 and wide(t .. "…") > width do t = t:gsub("[%z\1-\127\194-\244][\128-\191]*$", "") end
                lines[k] = t .. "…"
            end
        end
        return lines
    end
    Deck._wrap = wrap

    --- The paper: clipboard, sheet, rules, red margin line, then `items` (each on its row's
    --- line), the red pen's marks and `buttons` along the bottom. Records `self.zones`.
    function QuizScreen:paper(g, items, buttons, grade)
        local screen = self
        local Paper = W.WidgetContainer:extend{}
        local h = g.board_y + g.board_h + W.S(14) - (g.board_y - W.S(20))
        local top0 = g.board_y - W.S(20)
        function Paper:getSize() return W.Geom:new{ w = screen.dimen.w, h = h } end
        function Paper:paintTo(bb, x, y)
            local dy = y - top0
            local BB, GC, S = W.Blitbuffer, W.GC, W.S
            screen.zones = {}
            -- the clipboard: board, the clip
            GC.rounded(bb, x + g.board_x, dy + g.board_y, g.board_w, g.board_h, "#a89a86", BB.Color8(0xA8), S(10))
            GC.border(bb, x + g.board_x, dy + g.board_y, g.board_w, g.board_h, S(2), nil, BB.COLOR_BLACK, S(10))
            local cw, ch = S(150), S(40)
            local clx, cly = x + math.floor((screen.dimen.w - cw) / 2), dy + g.board_y - S(16)
            bb:paintRoundedRect(clx, cly, cw, ch, BB.Color8(0xC8), S(10))
            bb:paintBorder(clx, cly, cw, ch, S(2), BB.COLOR_BLACK, S(10))
            bb:paintRoundedRect(clx + S(30), cly + S(14), cw - S(60), S(10), BB.Color8(0x88), S(5))
            -- the sheet: white, ruled every R, the red margin line
            local px, py = x + g.x, dy + g.y
            bb:paintRect(px, py, g.w, g.h, BB.COLOR_WHITE)
            local K = Deck.CARD
            local blue = GC.ink(K.blue) or BB.Color8(K.blue_grey)
            local thin = math.max(1, S(1))
            for ry = g.R - thin, g.h - S(4), g.R do
                if GC.on() and bb.paintRectRGB32 then bb:paintRectRGB32(px, py + ry, g.w, thin, blue) else bb:paintRect(px, py + ry, g.w, thin, blue) end
            end
            GC.rect(bb, px + g.margin, py, math.max(1, S(2)), g.h, K.red, BB.Color8(K.red_grey))
            bb:paintBorder(px, py, g.w, g.h, math.max(1, S(1)), BB.COLOR_BLACK)
            -- what's written: each on its row's line (its baseline a little above the rule)
            local lift = S(6)
            local function lineY(row) return py + (row + 1) * g.R - thin end
            local RED, PENCIL = "#c92a2a", BB.COLOR_BLACK
            local function brush(x0, y0, x1, y1, t, hex)
                local n = math.max(math.abs(x1 - x0), math.abs(y1 - y0), 1)
                for k = 0, n do
                    local bx, by = math.floor(x0 + (x1 - x0) * k / n + 0.5), math.floor(y0 + (y1 - y0) * k / n + 0.5)
                    GC.rect(bb, bx - math.floor(t / 2), by - math.floor(t / 2), t, t, hex, PENCIL)
                end
            end
            for _i, it in ipairs(items) do
                local ly = lineY(it.row)
                if it.kind == "zone" then
                    screen.zones[#screen.zones + 1] = { x = px, y = py + it.row * g.R, w = g.w, h = (it.rows or 1) * g.R, fn = it.fn }
                elseif it.kind == "focus" then
                    bb:paintBorder(px + g.margin + S(4), py + it.row * g.R + S(2), g.w - g.margin - S(8), (it.rows or 1) * g.R - S(3), S(3), BB.COLOR_BLACK, S(6))
                elseif it.kind == "bubble" then
                    local r = math.floor(g.R * 0.3)
                    local bx, by = px + it.x + r, ly - lift - r + S(2)
                    if it.square then
                        -- (a box to tick: several right answers)
                        local side = 2 * r
                        bb:paintBorder(bx - r, by - r, side, side, S(2), it.grey and BB.COLOR_GRAY or BB.COLOR_BLACK)
                        if it.filled then
                            local t = math.max(2, S(3))
                            brush(bx - r + S(5), by, bx - S(2), by + r - S(5), t, nil)
                            brush(bx - S(2), by + r - S(5), bx + r - S(4), by - r + S(4), t, nil)
                        end
                    elseif it.filled then
                        bb:paintCircle(bx, by, r, BB.COLOR_DARK_GRAY)
                        bb:paintCircle(bx, by, r, BB.COLOR_BLACK, S(2))
                    else
                        bb:paintCircle(bx, by, r, it.grey and BB.COLOR_GRAY or BB.COLOR_BLACK, S(2))
                    end
                else
                    local tw = W.TextWidget:new{ text = it.text, face = it.face, bold = it.bold,
                        fgcolor = it.red and (GC.ink(RED) or BB.COLOR_BLACK) or (it.grey and BB.COLOR_DARK_GRAY or BB.COLOR_BLACK) }
                    local z = tw:getSize()
                    local tx = it.right and (px + g.w - S(16) - z.w) or (it.margin and (px + g.margin - S(8) - z.w) or (px + it.x))
                    local ty = ly - lift - tw:getBaseline()
                    tw:paintTo(bb, tx, ty)
                    if it.strike then bb:paintRect(tx, ty + math.floor(tw:getBaseline() * 0.62), z.w, math.max(1, S(2)), BB.COLOR_DARK_GRAY) end
                    -- (while the paper is being corrected, QuizScreen:correct: only so much of each mark)
                    local part = it.mark and Deck.markPart(it.mark, screen.mark_t, screen.mark_crossed) or 1
                    if it.mark == "x" and part > 0 then
                        -- the red pen's ✗ over a wrong pick: one stroke, then the other
                        local t = math.max(2, S(3))
                        local f1, f2 = math.min(1, part * 2), math.max(0, part * 2 - 1)
                        local ax, ay, bx, by = tx - S(6), ly - g.R + S(6), tx + z.w + S(6), ly - S(4)
                        brush(ax, ay, math.floor(ax + (bx - ax) * f1), math.floor(ay + (by - ay) * f1), t, RED)
                        if f2 > 0 then
                            local cx0, cy0, dx0, dy0 = tx + z.w + S(4), ly - g.R + S(4), tx - S(4), ly - S(2)
                            brush(cx0, cy0, math.floor(cx0 + (dx0 - cx0) * f2), math.floor(cy0 + (dy0 - cy0) * f2), t, RED)
                        end
                    elseif it.mark == "circle" and part > 0 then
                        -- a loop of the red pen round the right answer (open, a little past where it began)
                        local cx, cy = tx + z.w / 2, ly - lift - tw:getBaseline() * 0.35
                        local rx, ry = z.w / 2 + S(14), g.R * 0.62
                        local t = math.max(2, S(3))
                        local prev
                        for k = 0, math.floor(72 * part) do
                            local a = -1.9 + k / 72 * (2 * math.pi + 0.5)
                            local grow = 1 + 0.06 * k / 72
                            local p = { math.floor(cx + math.cos(a) * rx * grow), math.floor(cy + math.sin(a) * ry * grow) }
                            if prev then brush(prev[1], prev[2], p[1], p[2], t, RED) end
                            prev = p
                        end
                    end
                    tw:free()
                end
            end
            -- the grade, circled at the top right
            if grade then
                local big = W.TextWidget:new{ text = grade.big, face = grade.face, fgcolor = GC.ink(RED) or BB.COLOR_BLACK }
                local sm = W.TextWidget:new{ text = grade.small, face = grade.small_face, fgcolor = GC.ink(RED) or BB.COLOR_BLACK }
                local gw = math.max(big:getSize().w, sm:getSize().w) + S(40)
                local gh = big:getSize().h + sm:getSize().h + S(16)
                local gx, gy = px + g.w - S(16) - gw, py + math.floor(g.R * 0.6)
                big:paintTo(bb, gx + math.floor((gw - big:getSize().w) / 2), gy + S(8))
                sm:paintTo(bb, gx + math.floor((gw - sm:getSize().w) / 2), gy + S(8) + big:getSize().h - S(4))
                local cx, cy, rx, ry = gx + gw / 2, gy + gh / 2, gw / 2, gh / 2
                local prev
                for k = 0, 90 do
                    local a = -1.7 + k / 90 * (2 * math.pi + 0.4)
                    local p = { math.floor(cx + math.cos(a) * rx * (1 + 0.05 * k / 90)), math.floor(cy + math.sin(a) * ry) }
                    if prev then brush(prev[1], prev[2], p[1], p[2], math.max(2, S(3)), RED) end
                    prev = p
                end
                big:free(); sm:free()
            end
            -- the buttons along the bottom of the sheet, right-aligned (two rows when they don't fit)
            local by = py + g.h - S(14) - g.bh
            local bxr = px + g.w - S(16)
            for k = #buttons, 1, -1 do
                local b = buttons[k]
                local tw = W.TextWidget:new{ text = b.text, face = b.face, fgcolor = b.primary and BB.COLOR_WHITE or (b.enabled == false and BB.COLOR_DARK_GRAY or BB.COLOR_BLACK) }
                local bw = tw:getSize().w + S(28)
                if bxr - bw < px + g.margin + S(10) then bxr, by = px + g.w - S(16), by - g.bh - S(8) end
                local bx = bxr - bw
                if b.primary then bb:paintRoundedRect(bx, by, bw, g.bh, BB.COLOR_BLACK, S(5))
                else
                    bb:paintRoundedRect(bx, by, bw, g.bh, BB.COLOR_WHITE, S(5))
                    bb:paintBorder(bx, by, bw, g.bh, S(2), b.enabled == false and BB.COLOR_GRAY or BB.COLOR_BLACK, S(5))
                end
                tw:paintTo(bb, bx + S(14), by + math.floor((g.bh - tw:getSize().h) / 2))
                tw:free()
                if b.enabled ~= false then screen.zones[#screen.zones + 1] = { x = bx, y = by, w = bw, h = g.bh, fn = b.fn, button = true } end
                bxr = bx - S(10)
            end
        end
        return Paper:new{}
    end

    --- The rows the paper can be written on above its buttons (`button_rows` rows of them).
    local function rowsFor(g, button_rows)
        return math.floor((g.h - W.S(14) - button_rows * (g.bh + W.S(8))) / g.R) - 1
    end

    function QuizScreen:build()
        local sw, sh = self.dimen.w, self.dimen.h
        local s = self.state
        local NoteBar = require("gzreader_notebar")
        local bar_h = NoteBar.height()
        local g = self:geometry(sw, sh, bar_h)
        local F = self:faces()
        self.row_h = g.R
        local done = Quiz.finished(s)
        local bar = self:bar(sw, done and _("Quiz") or T(_("Quiz \u{00B7} Card %1 of %2"), s.at, #s.queue))
        local items, buttons, grade = {}, {}, nil
        local function add(it) items[#items + 1] = it end
        local function text(row, x, str, face, o)
            o = o or {}
            add({ row = row, x = (g.cx - g.x) + (x or 0), text = str, face = face, bold = o.bold, red = o.red, grey = o.grey,
                strike = o.strike, mark = o.mark, right = o.right, margin = o.margin })
        end
        if done then
            self:paperEnd(g, F, add, text, buttons, function(gr) grade = gr end)
        else
            self:paperTurn(g, F, add, text, buttons)
        end
        for _i, b in ipairs(buttons) do b.face = b.face or F.btn end
        self.paper_items, self.paper_buttons, self.paper_grade = items, buttons, grade -- (what's on the paper: tests and tours read it)
        self[1] = W.FrameContainer:new{ width = sw, height = sh, padding = 0, bordersize = 0, background = W.Blitbuffer.Color8(0xF1),
            W.VerticalGroup:new{ align = "left", bar, self:paper(g, items, buttons, grade) } }
    end

    --- A card: the deck's name, the question numbered in the margin, its answers as bubbles
    --- (or, turned over by hand, its answer written in red under it), the note once answered.
    function QuizScreen:paperTurn(g, F, add, text, buttons)
        local s = self.state
        local t = Quiz.turn(s)
        local choose = #t.options > 0
        local answered = s.picked ~= nil or s.revealed
        local keys = not W.Touch.on()
        local max_row = rowsFor(g, keys and 0 or 1) - (keys and 1 or 0)
        text(1, 0, wrap(F.title, T(_("%1 \u{00B7} Quiz"), self.deck_name or _("Flashcards")), g.cw - W.S(80), true, 1)[1], F.title, { bold = true })
        text(1, 0, T("%1 / %2", s.at, #s.queue), F.small, { grey = true, right = true })
        local several = Quiz.several(t)
        local line2 = choose and (several and T(_("Choose all %1 right answers, then Check."), #Quiz.rights(t.card)) or _("Choose one answer for each card."))
            or _("Read it, then turn it over: did you know it?")
        text(2, 0, (s.at == 1 and self.note) or line2, F.small, { grey = true })
        local row = 4
        text(row, 0, s.at .. ".", F.num, { bold = true, margin = true })
        for k, l in ipairs(wrap(F.q, Deck.plain(t.card.q), g.cw, true, 3)) do text(row + k - 1, 0, l, F.q, { bold = true }) end
        row = row + #wrap(F.q, Deck.plain(t.card.q), g.cw, true, 3) + 1
        self.option_rows = {}
        if choose then
            local bub = math.floor(g.R * 0.6) + W.S(26) -- (room for the red pen's loop between bubble and words)
            for i, option in ipairs(t.options) do
                local right = Quiz.isRight(t.card, option)
                -- (one answer: the bubble filled; several: each box ticked)
                local picked = several and (s.ticked or {})[i] == true or s.picked == i
                local key = keys and W.Touch.keys() and Deck.KEYS[i] or nil
                local lines = wrap(right and s.picked and F.optb or F.opt, Deck.plain(option), g.cw - bub - (key and W.S(30) or 0), right and s.picked ~= nil, 2)
                if not s.picked and self.focus == i then add({ kind = "focus", row = row, rows = #lines }) end
                add({ kind = "bubble", row = row, x = (g.cx - g.x) + (key and W.S(30) or 0), filled = picked, square = several,
                    grey = s.picked ~= nil and not picked and not right })
                if key then text(row, 0, key, F.lineb, { bold = true, grey = true }) end
                for k, l in ipairs(lines) do
                    text(row + k - 1, bub + (key and W.S(30) or 0), l, (right and s.picked) and F.optb or F.opt, {
                        bold = right and s.picked ~= nil, grey = s.picked ~= nil and not right and not picked,
                        mark = k == 1 and s.picked and (picked and not right and "x" or (right and "circle")) or nil })
                end
                if not s.picked then add({ kind = "zone", row = row, rows = #lines, fn = function() self:onPickIndex(i) end }) end
                self.option_rows[i] = row
                row = row + #lines
                if row > max_row - 2 then break end
            end
        elseif s.revealed then
            for k, l in ipairs(wrap(F.hand, Deck.plain(t.card.a), g.cw, false, 3)) do text(row + k - 1, 0, l, F.hand, { red = true }) end
            row = row + #wrap(F.hand, Deck.plain(t.card.a), g.cw, false, 3)
        end
        -- the card's note, in red, once answered
        if answered and t.card.note and row < max_row then
            row = row + 1
            local note = (Deck.NOTE_NAMES[t.card.kind or "note"] or _("Note")) .. ": " .. Deck.plain(t.card.note)
            for k, l in ipairs(wrap(F.handsm, note, g.cw, false, math.max(1, max_row - row + 1))) do text(row + k - 1, 0, l, F.handsm, { red = true }) end
        end
        if keys then
            local h = choose and (s.picked and _("Press: next")
                    or (several and (W.Touch.keys() and T(_("%1\u{2013}%2 or \u{25B2}\u{25BC} Press: tick     \u{25B6} check"), Deck.KEYS[1], Deck.KEYS[#t.options])
                        or _("\u{25B2}\u{25BC} Press: tick     \u{25B6} check"))
                    or (W.Touch.keys() and T(_("%1\u{2013}%2 or \u{25B2}\u{25BC} Press: choose"), Deck.KEYS[1], Deck.KEYS[#t.options]) or _("\u{25B2}\u{25BC} Press: choose"))))
                or (s.revealed and _("\u{25C0} Again     \u{25B6} Got it") or _("Press: show answer"))
            text(max_row + 1, 0, h .. "     " .. _("Back: stop"), F.small, { grey = true })
            return
        end
        if choose then
            if s.picked then buttons[1] = { text = _("Next"), primary = true, fn = function() self:onPress() end }
            elseif several then
                buttons[1] = { text = _("Check"), primary = true, enabled = next(s.ticked or {}) ~= nil, fn = function() self:onCheck() end }
            end
        elseif not s.revealed then
            buttons[1] = { text = _("Show answer"), primary = true, fn = function() self:onPress() end }
        else
            buttons[1] = { text = _("Again"), fn = function() self:onAgain() end }
            buttons[2] = { text = _("Got it"), primary = true, fn = function() self:onGotIt() end }
        end
    end

    --- May this quiz's result be saved? (A Memos deck's, any of its cards, a retake of the
    --- missed ones too, as the fork's; or a book's quiz whose cards' decks are in Memos:
    --- `save_to`, gzreader_flashcards.lua.)
    function QuizScreen:canSave()
        if self.save_to then return self.save_to.can(self.state) == true end
        -- (a quiz on some of the cards too, as the fork's: "Missed last time" follows what's still wrong)
        return self.memo ~= nil and self.memo.name ~= nil
    end

    --- The save button's words: "Save to Memos" ("Save to Memos (2 decks)": a book's quiz).
    function QuizScreen:saveLabel(done)
        if self.save_to and self.save_to.label then return self.save_to.label(self.state, done) end
        return done and _("Saved to Memos") or _("Save to Memos")
    end

    --- The end: the grade circled, how long, last time, the cards missed with their
    --- corrections (and notes) in red; Retake the missed / Retake all / Save to Memos.
    function QuizScreen:paperEnd(g, F, add, text, buttons, setGrade)
        local s = self.state
        if not self.reported then
            self.reported = true
            Log.info("flashcards: a quiz of", s.total, "cards,", s.right, "right first time")
            if self.on_done then pcall(self.on_done, s) end
        end
        local keys = not W.Touch.on()
        local whole = self.asked == self.cards
        local pct = s.total > 0 and math.floor(s.right / s.total * 100 + 0.5) or 0
        setGrade({ big = T("%1/%2", s.right, s.total), small = pct .. "%", face = F.grade, small_face = F.handsm })
        -- (the grade takes the top right: the name stops short of it)
        local gw = W.TextWidget:new{ text = T("%1/%2", s.right, s.total), face = F.grade }:getSize().w + W.S(60)
        text(1, 0, wrap(F.title, T(_("%1 \u{00B7} Quiz"), self.deck_name or _("Flashcards")), g.cw - gw, true, 1)[1], F.title, { bold = true })
        local facts = { s.total == 1 and _("1 card") or T(_("%1 cards"), s.total), Deck.formatTime(s.seconds) }
        if self.previous and whole then facts[#facts + 1] = T(_("last time %1 of %2"), self.previous.right, self.previous.total) end
        text(2, 0, table.concat(facts, " \u{00B7} "), F.small, { grey = true })
        local said = whole and Deck.comment(s, self.previous)
        if #s.missed == 0 then said = _("Every one right!") end
        if said then text(3, 0, said, F.hand, { red = true }) end
        -- the buttons
        if not keys then
            if #s.missed > 0 then buttons[#buttons + 1] = { text = T(_("Retake the %1 missed"), #s.missed), primary = true, fn = function() self:onMissed() end } end
            buttons[#buttons + 1] = { text = _("Retake all"), primary = #s.missed == 0, fn = function() self:again() end }
            if self:canSave() then
                buttons[#buttons + 1] = { text = self:saveLabel(self.saved), enabled = not self.saved, fn = function() self:onSave() end }
            end
        end
        local button_rows = keys and 0 or 1
        -- (two rows of buttons when they won't fit in one: measured as the paper does)
        if not keys then
            local need = 0
            for _i, b in ipairs(buttons) do need = need + W.TextWidget:new{ text = b.text, face = F.btn }:getSize().w + W.S(38) end
            if need > g.w - g.margin - W.S(26) then button_rows = 2 end
        end
        local max_row = rowsFor(g, button_rows) - (keys and 2 or 0)
        if #s.missed == 0 then return self:endKeys(text, max_row, keys, F) end
        text(5, 0, T(_("MISSED \u{00B7} %1"), #s.missed), F.label, { bold = true, grey = true })
        -- the corrections: "3. to eat — beber (struck) comer (in red)", the note under it
        local RT = require("ui/rendertext")
        local function wide(face, str, bold) return RT:sizeUtf8Text(0, 100000, face, str, true, bold).x end
        local lines = {}
        for _i, c in ipairs(s.missed) do
            lines[#lines + 1] = { c = c }
            if c.note then lines[#lines + 1] = { note = c.note } end
        end
        local fits = max_row - 5
        if #lines > fits then fits = fits - 1 end -- (a line saying there's more)
        self.end_from = math.max(0, math.min(self.end_from or 0, #lines - fits))
        local row = 6
        for k = self.end_from + 1, math.min(#lines, self.end_from + fits) do
            local l = lines[k]
            if l.c then
                local c = l.c
                text(row, 0, (c.num or "\u{2022}") .. ".", F.lineb, { bold = true, margin = true })
                local x = 0
                local q = Deck.plain(c.q) .. " \u{2014} "
                local qw = math.min(wide(F.line, q), math.floor(g.cw * 0.5))
                local qs = wrap(F.line, q, qw + 1, false, 1)[1]
                text(row, x, qs, F.line)
                x = x + wide(F.line, qs) + W.S(4)
                if c.picked then
                    local p = wrap(F.line, Deck.plain(c.picked), math.floor((g.cw - x) * 0.45), false, 1)[1]
                    text(row, x, p, F.line, { grey = true, strike = true })
                    x = x + wide(F.line, p) + W.S(10)
                end
                text(row, x, wrap(F.hand, Deck.plain(c.a), g.cw - x, false, 1)[1], F.hand, { red = true })
            else
                text(row, W.S(22), wrap(F.handsm, Deck.plain(l.note), g.cw - W.S(22), false, 1)[1], F.handsm, { red = true })
            end
            row = row + 1
        end
        if #lines > fits then
            text(keys and (max_row + 1) or max_row, 0, T(_("%1\u{2013}%2 of %3 lines \u{00B7} swipe or \u{25B2}\u{25BC} for more"), self.end_from + 1,
                math.min(#lines, self.end_from + fits), #lines), F.small, { grey = true })
        end
        self.end_lines = #lines
        return self:endKeys(text, max_row, keys, F)
    end

    function QuizScreen:endKeys(text, max_row, keys, F)
        if not keys then return end
        local s = self.state
        local parts = { _("Press: retake all") }
        if #s.missed > 0 and W.Touch.keys() then parts[#parts + 1] = _("M: retake the missed") end
        if self:canSave() and not self.saved and W.Touch.keys() then parts[#parts + 1] = _("S: save to Memos") end
        if self.saved then parts[#parts + 1] = self:saveLabel(true) end
        parts[#parts + 1] = _("Back: the deck")
        text(max_row + 2, 0, table.concat(parts, "   "), F.small, { grey = true })
    end

    --- A tap on the paper: an answer's row, or a button.
    function QuizScreen:onTapPaper(_arg, ges)
        local p = ges and ges.pos
        if not p then return false end
        for k = #(self.zones or {}), 1, -1 do
            local z = self.zones[k]
            if p.x >= z.x and p.x < z.x + z.w and p.y >= z.y and p.y < z.y + z.h then z.fn(); return true end
        end
        return false
    end

    --- A mark of the pen (or a finger) on the paper, `pts` the way it went: the answer it's
    --- round or on is chosen, as a tap on it would (only while there are answers to choose).
    function QuizScreen:markAt(pts)
        if Quiz.finished(self.state) then return false end
        local z = Deck.markedZone(pts, self.zones, self.row_h)
        if not z then return false end
        Log.info("flashcards: an answer marked on the quiz's paper (not tapped)")
        z.fn()
        return true
    end

    --- The pen or a finger moving on the paper: the way it goes kept (at most PATH_MAX points).
    function QuizScreen:onPanPaper(_arg, ges)
        local p = ges and ges.pos
        if not p or Quiz.finished(self.state) then return false end
        self.path = self.path or {}
        if #self.path < Deck.PATH_MAX then self.path[#self.path + 1] = { p.x, p.y } end
        return true
    end
    function QuizScreen:onHoldPanPaper(arg, ges) return self:onPanPaper(arg, ges) end

    --- Lifted: what it marked.
    function QuizScreen:onPanReleasePaper(_arg, ges)
        local path = self.path
        self.path = nil
        if not path then return false end
        if ges and ges.pos then path[#path + 1] = { ges.pos.x, ges.pos.y } end
        self:markAt(path)
        return true
    end
    function QuizScreen:onHoldReleasePaper(arg, ges) return self:onPanReleasePaper(arg, ges) end

    --- A swipe up or down on the end's list: more of it. On a question: a quick mark of the pen.
    function QuizScreen:onSwipePaper(_arg, ges)
        self.path = nil
        if ges and not Quiz.finished(self.state) then
            -- (a short one only: a swipe across the page isn't a mark)
            if (tonumber(ges.distance) or 0) > Deck.MARK_SWIPE * (self.row_h or 0) then return false end
            return self:markAt(Deck.swipePoints(ges.pos, ges.direction, ges.distance))
        end
        if not Quiz.finished(self.state) or not ges then return false end
        if ges.direction == "north" then return self:moveFocus(1) end
        if ges.direction == "south" then return self:moveFocus(-1) end
        return false
    end

    function QuizScreen:redraw(how)
        self:stopCorrecting()
        self:build()
        W.UIManager:setDirty(self, how or "partial")
    end

    --- The red pen stops where it is (the paper is about to change, or is put away).
    function QuizScreen:stopCorrecting()
        self.mark_t, self.mark_crossed = nil, nil
        self.mark_run = (self.mark_run or 0) + 1
    end

    --- An answer just given: the red pen corrects the paper a stroke at a time (the ✗ over a
    --- wrong pick, then the loop round the right answer), Deck.MARK_FRAMES pictures
    --- Deck.MARK_GAP apart. Anything done meanwhile shows it finished (redraw).
    function QuizScreen:correct()
        local crossed, any = false, false
        for _i, it in ipairs(self.paper_items or {}) do
            if it.mark then any = true end
            if it.mark == "x" then crossed = true end
        end
        if not any then return end
        local frames = crossed and Deck.MARK_FRAMES.crossed or Deck.MARK_FRAMES.right
        local run = (self.mark_run or 0) + 1
        self.mark_run, self.mark_crossed = run, crossed
        local n = 1
        self.mark_t = n / frames -- (the first picture: painted with the answer's own redraw)
        local function step()
            if self.mark_run ~= run or self.closed then return end
            n = n + 1
            if n >= frames then
                self.mark_t, self.mark_crossed = nil, nil
            else
                self.mark_t = n / frames
                W.UIManager:scheduleIn(Deck.MARK_GAP, step)
            end
            W.UIManager:setDirty(self, "ui")
        end
        W.UIManager:scheduleIn(Deck.MARK_GAP, step)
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
        local right = Quiz.pick(s, i)
        if right == nil then return true end
        self:redraw()
        if type(right) == "boolean" then self:correct() end -- (answered, not a box ticked)
        return true
    end

    --- Several right answers: the ticked ones checked.
    function QuizScreen:onCheck()
        local s = self.state
        local t = Quiz.turn(s)
        if not Quiz.several(t) or s.picked then return true end
        if Quiz.check(s) == nil then return true end
        self.focus = nil
        self:redraw()
        self:correct()
        return true
    end

    function QuizScreen:onPickKey(_arg, key)
        for i, k in ipairs(Deck.KEYS) do if key and key.key == k then return self:onPickIndex(i) end end
        return true
    end

    function QuizScreen:moveFocus(dir)
        local s = self.state
        local t = Quiz.turn(s)
        if Quiz.finished(s) then
            -- (the end: more of the corrections)
            if (self.end_lines or 0) > 0 then
                self.end_from = math.max(0, (self.end_from or 0) + dir * 4)
                self:redraw("ui")
            end
            return true
        end
        if not t or #t.options == 0 or s.picked then return true end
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
                -- (several right answers: Press ticks the one chosen, ▶ checks)
                if self.focus then return self:onPickIndex(self.focus) end
                if Quiz.several(t) then return self:onCheck() end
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
    function QuizScreen:onGotIt()
        local t = Quiz.turn(self.state)
        if Quiz.several(t) and not self.state.picked then return self:onCheck() end
        return self:mark(true)
    end

    function QuizScreen:onClose()
        if not Quiz.finished(self.state) and self.on_done then pcall(self.on_done, self.state) end -- (stopped: what was answered counts)
        self.closed = true
        self:stopCorrecting()
        W.UIManager:close(self, "full")
        return true
    end

    --- Put away any way at all: the red pen stops.
    function QuizScreen:onCloseWidget()
        self.closed = true
        self:stopCorrecting()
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
        list[i] = { q = c.q, a = c.a, note = c.note, kind = c.kind, wrong = c.wrong or {}, answers = c.answers, key = c.key, deck = c.deck }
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
    -- (only the cards chosen are asked about; a late answer for the whole deck is kept all the same)
    local deck = cards
    if o.only and #o.only > 0 and #o.only < #cards then cards = o.only end
    local function start(with, why)
        if started then return end
        started = true
        if waiting then W.UIManager:close(waiting); waiting = nil end
        local any = false
        for _i, c in ipairs(with) do if #c.wrong > 0 and not c.own then any = true end end
        local asked = #with > 0 and with or Deck.withChoices(cards, nil)
        local v = quizScreen():new{ cards = asked, deck_name = name, note = Deck.whyPlain(why), ai_note = any,
            memo = m, plugin = plugin, whole = #asked == #deck, previous = o.previous, on_saved = o.on_saved }
        W.UIManager:show(v, "full")
    end
    Deck.choices(plugin, m, cards, start, deck)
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
