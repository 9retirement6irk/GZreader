--[[--
Flashcards: question-and-answer cards made from what you read by your AI
service (gzreader_ai.lua), kept as notes in Memos, and a quiz on the Kindle.

Making cards (with an AI key set up):
- **From this chapter**: the quick panel's **Flashcards** in a book. The
  chapter you're in is sent (its first Flashcards.MAX_TEXT bytes), with the
  book's title and author; asked first, with how much will go.
- **From selected text**: **Flashcards (AI)** in the selection menu (under
  More, in ZenOS's row). The selection is sent.
The cards come back to check on the deck screen (the Notes tab's,
gzreader_flashdeck.lua): **Save** keeps them, **Cancel** drops them. Each has
a short answer and a note, why it's right (the AI's "Why:" line).

A deck is a Memos note, so it's in Memos' web app to read and edit:

    #flashcards
    **Flashcards: Moby-Dick** · Chapter 16

    <details>
    <summary>What is a lay?</summary>

    A sailor's share of the voyage's profit.

    > [!NOTE]
    > Ishmael's is the 300th lay: a tiny share for a green hand.

    </details>

(each card a folded section, its question the title: Memos' web app and the
note on the Kindle show the question, and a tap opens its answer; the
callout is the card's note, drawn under the answer by the Memos fork and by
GZreader's deck screen. Flashcards.parse reads them back, and `Q:` / `A:` /
`Why:` lines too). The Kindle
keeps its own copy of the decks it made, so the quiz works with Wi-Fi off.

The quiz (the same tile, **Quiz me**), on the Notes tab's quiz screen: a card
at a time, large; tap **Show answer** (the note shows under it), then
**Again** or **Got it**; at the end the score, how long it took and the cards
missed. **See this book's cards** shows them on the deck screen. Cards move up a box each time you
get them (seen again after 1, 3, 7, then 14 days) and back to the first
box when missed (seen again in the same quiz). Where each card is is kept
on the Kindle (gzreader_flashcards.lua in GZreader's settings).
]]

local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local Cards = {
    MAX_TEXT = 12000, -- bytes of a chapter sent
    MAX_BOOK = 48000, -- bytes of a whole book sent (the start of each chapter, shared out)
    BATCH = 25, -- cards asked for in one go (more: asked again, the questions so far left out)
    MAX_COUNT = 100,
    MAX_SELECTION = 4000,
    COUNT = 10, -- cards asked for from a chapter
    COUNT_SELECTION = 5,
    MAX_TOKENS = 1800,
    DAYS = { 1, 3, 7, 14 }, -- a card in box n is due this many days after it was last seen
    QUIZ_MAX = 20, -- cards in one quiz
    TAG = "flashcards",
    KEY = "15_gz_flashcards",
}

---------------------------------------------------------------- the deck as text

--- `text` cut to at most `max` bytes, never inside a UTF-8 character.
local function cut(text, max)
    if #text <= max then return text end
    local n = max
    while n > 0 and text:byte(n + 1) and text:byte(n + 1) >= 0x80 and text:byte(n + 1) < 0xC0 do n = n - 1 end
    return text:sub(1, n)
end
Cards.cut = cut

--- The cards in `text`: { { q, a } } from folded sections (`<details>`, the
--- question its `<summary>`, the answer inside) and from lines "Q: …" and
--- "A: …" (an answer may run on over the next lines, until a blank line or
--- the next Q). Pure.
function Cards.parse(text)
    local out, cur, in_answer = {}, nil, false
    local lines = {}
    for line in (tostring(text or "") .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
    local Blocks = require("gzreader_blocks")
    local i = 1
    while i <= #lines do
        local line = lines[i]
        -- a folded section: its title (on this line or the next) the question, what's in it the answer
        local sec
        if line:match("^[ \t]*<details[^>]*>[ \t]*$") and lines[i + 1] and lines[i + 1]:match("^[ \t]*<summary>") then
            sec = Blocks.sectionStart(line .. "\n" .. lines[i + 1])
            if sec then i = i + 1 end
        elseif line:match("^[ \t]*<details") then
            sec = Blocks.sectionStart(line)
        end
        if sec then
            local body = {}
            i = i + 1
            while i <= #lines and not lines[i]:match("^[ \t]*</details>[ \t]*$") do
                body[#body + 1] = (lines[i]:gsub("%s+$", ""))
                i = i + 1
            end
            -- (its answer and its note: a callout in it, else what follows the answer's first
            -- paragraph, as the Memos fork reads a card: gzreader_flashdeck.lua Deck.splitAnswer)
            local whole = table.concat(body, "\n")
            if sec.title:match("%S") and whole:match("%S") then
                local c = require("gzreader_flashdeck").card(sec.title, whole)
                out[#out + 1] = { q = c.q, a = c.a, note = c.note, kind = c.kind, choices = c.choices, answers = c.answers }
            end
            cur, in_answer = nil, false
            line = ""
        end
        i = i + 1
        local q = line:match("^%s*[Qq]%s*[:.]%s*(.-)%s*$")
        local a = line:match("^%s*[Aa]%s*[:.]%s*(.-)%s*$")
        local why = line:match("^%s*[Ww][Hh][Yy]%s*:%s*(.-)%s*$")
        local wrong = line:match("^%s*[Ww][Rr][Oo][Nn][Gg]%s*:%s*(.-)%s*$")
        if wrong and cur and cur.a then
            -- (a quiz question's wrong answers, "Wrong: x | y | z": a multiple-choice question)
            cur.choices = cur.choices or {}
            for w in (wrong .. "|"):gmatch("([^|]*)|") do
                w = w:gsub("^%s+", ""):gsub("%s+$", "")
                if w ~= "" and w ~= cur.a then cur.choices[#cur.choices + 1] = w end
            end
            if #cur.choices == 0 then cur.choices = nil end
            in_answer = false
        elseif why and cur and cur.a then
            -- (the AI's "Why:" line: the card's note, why the answer is right)
            if why ~= "" then cur.note = cur.note and (cur.note .. "\n" .. why) or why end
            in_answer = false
        elseif q and q ~= "" then
            cur = { q = q }
            in_answer = false
        elseif a and cur and not cur.a then
            cur.a = a
            in_answer = true
            out[#out + 1] = cur
        elseif in_answer and cur and line:match("%S") then
            cur.a = cur.a .. "\n" .. (line:gsub("^%s+", ""))
        else
            in_answer = false
            -- (a blank line after a question with no answer yet: that question had none)
            if cur and not cur.a and not line:match("%S") then cur = nil end
        end
    end
    local good = {}
    for _i, c in ipairs(out) do if c.a and c.a:match("%S") then good[#good + 1] = c end end
    return good
end

--- A deck as a Memos note's text. Pure.
function Cards.noteText(deck)
    local head = T("**%1**", T(_("Flashcards: %1"), tostring(deck.title or _("a book"))))
    if deck.part and deck.part ~= "" then head = head .. " \u{00B7} " .. deck.part end
    local out = { "#" .. Cards.TAG, head, "" }
    -- (each card a folded section, its question the title, as Memos' web app writes one)
    local Blocks = require("gzreader_blocks")
    for _i, c in ipairs(deck.cards) do
        out[#out + 1] = Blocks.sectionMarkdown((tostring(c.q):gsub("\n", " ")))
        out[#out + 1] = ""
        if c.choices and #c.choices > 0 then
            -- (a multiple-choice question: a task list, the right answers ticked, as the fork writes one)
            for _j, r in ipairs(c.answers or { c.a }) do out[#out + 1] = "- [x] " .. (tostring(r):gsub("\n", " ")) end
            for _j, w in ipairs(c.choices) do out[#out + 1] = "- [ ] " .. (tostring(w):gsub("\n", " ")) end
        else
            out[#out + 1] = c.a
        end
        out[#out + 1] = ""
        -- (why it's right: a callout, which Memos and the fork draw under the answer)
        if c.note and c.note:match("%S") then
            out[#out + 1] = "> [!" .. string.upper(c.kind or "note") .. "]"
            for l in (c.note .. "\n"):gmatch("([^\n]*)\n") do out[#out + 1] = (l ~= "" and ("> " .. l) or ">") end
            out[#out + 1] = ""
        end
        out[#out + 1] = "</details>"
        out[#out + 1] = ""
    end
    return (table.concat(out, "\n"):gsub("\n+$", ""))
end

--- A card's own key (its question and answer), for where it is in the boxes. Pure.
function Cards.cardKey(c)
    local s = (c.q or "") .. "\0" .. (c.a or "")
    local h = 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
    return string.format("%08x", h)
end

---------------------------------------------------------------- asking

Cards.SYSTEM = "You make flashcards for someone reading a book on an e-reader, to help them remember it. "
    .. "Each card is a short question and a short answer, about the text you are given and nothing else. "
    .. "Ask about what matters: people, events, ideas, terms and why things happen, not trivia like page numbers. "
    .. "Keep each answer short: a word, a name or a phrase, so it can be one of several choices. "
    .. "Under it, explain in one short sentence why the answer is right, from the text. "
    .. "Reply with only the cards, each as a line starting \"Q: \", the next line starting \"A: \" and the next starting \"Why: \", with a blank line between cards. "
    .. "No numbering, no Markdown, no other text."

Cards.QUIZ_SYSTEM = "You write multiple-choice quiz questions for someone reading a book on an e-reader, to check they remember it. "
    .. "Each question is about the text you are given and nothing else: people, events, ideas, terms and why things happen, not trivia like page numbers. "
    .. "Give the right answer and three wrong ones that sound likely but are clearly wrong to someone who read it, all short (a word, a name or a phrase) and alike in length and style. "
    .. "Under them, explain in one short sentence why the answer is right, from the text. "
    .. "Reply with only the questions, each as a line starting \"Q: \", the next line starting \"A: \" (the right answer), "
    .. "the next starting \"Wrong: \" (the three wrong answers separated by \" | \") and the next starting \"Why: \", with a blank line between questions. "
    .. "No numbering, no Markdown, no other text."

--- The question for the service: { system, text, max_tokens, what } (`quiz`: multiple-choice
--- questions, each with three wrong answers). Pure.
function Cards.question(title, authors, part, text, count, quiz, avoid, whole)
    local book = T("\"%1\"", tostring(title or ""))
    if type(authors) == "string" and authors:match("%S") then book = book .. " by " .. (authors:gsub("\n", ", ")) end
    local q = "The book: " .. book .. (part and part ~= "" and ("\nThe part: " .. part) or "") .. "\n\n"
        .. (whole and "The text (the start of each chapter, from across the whole book):\n" or "The text:\n") .. text .. "\n\n"
        .. "Write " .. tostring(count or Cards.COUNT) .. (quiz and " multiple-choice questions" or " flashcards")
        .. " about this text" .. (whole and ", spread across the whole book" or "") .. ", in the language of the text."
    -- (a second batch: not the questions already written)
    if avoid and #avoid > 0 then
        q = q .. "\n\nThese are already written; ask about other things:\n- " .. cut(table.concat(avoid, "\n- "), 6000)
    end
    -- (more cards, longer answers: room for them, up to 20 questions with their wrong answers)
    local per = quiz and 110 or 90
    local tokens = math.max(Cards.MAX_TOKENS, (count or Cards.COUNT) * per + 200)
    return { system = quiz and Cards.QUIZ_SYSTEM or Cards.SYSTEM, text = q, max_tokens = tokens, what = quiz and "quiz" or "flashcards", timeout = 120 }
end

--- The chapter you're in, as text: { text, part (its title), cut (true when
--- only its start is sent) }, or nil (a PDF: no chapters to take text from).
function Cards.chapter(ui)
    local ok, res = pcall(function()
        if not ui.rolling then return nil end
        local doc, toc = ui.document, ui.toc
        local page = doc:getCurrentPage()
        local total = doc:getPageCount()
        local first = toc:isChapterStart(page) and page or (toc:getPreviousChapter(page) or 1)
        local nxt = toc:getNextChapter(page) or (total + 1)
        local xp0 = doc:getPageXPointer(first)
        local xp1 = nxt <= total and doc:getPageXPointer(nxt) or nil
        -- (the contents' own places when it has them: a chapter starting halfway down a page
        -- doesn't take the end of the one before)
        local e0, e1 = Cards.tocBounds(toc, page)
        if e0 then xp0 = e0; xp1 = e1 end
        local text
        if xp1 then text = doc:getTextFromXPointers(xp0, xp1)
        else
            -- (the last chapter: to the end of the book)
            local last = doc:getPageXPointer(total)
            text = doc:getTextFromXPointers(xp0, last)
        end
        if type(text) ~= "string" or not text:match("%S") then return nil end
        text = text:gsub("[ \t]+", " "):gsub("\n%s*\n+", "\n\n")
        local title = toc:getTocTitleByPage(page)
        local was = #text
        text = cut(text, Cards.MAX_TEXT)
        return { text = text, part = (type(title) == "string" and title ~= "") and title or nil, cut = #text < was, pages = nxt - first }
    end)
    if ok then return res end
    Log.warn("flashcards: the chapter's text couldn't be read:", tostring(res))
    return nil
end

--- The whole book, as text: the start of each of its chapters (the contents' top level, or
--- its pages in even parts when it has none), MAX_BOOK shared out. { text, part, cut,
--- chapters, whole = true }, or nil (a PDF or a comic).
function Cards.book(ui)
    local ok, res = pcall(function()
        if not ui.rolling then return nil end
        local doc, toc = ui.document, ui.toc
        local total = doc:getPageCount()
        if toc.fillToc then toc:fillToc() end
        local spans = {}
        local list = type(toc.toc) == "table" and toc.toc or {}
        local top = math.huge
        for _i, e in ipairs(list) do if type(e.xpointer) == "string" then top = math.min(top, e.depth or 1) end end
        local entries = {}
        for _i, e in ipairs(list) do if type(e.xpointer) == "string" and (e.depth or 1) == top then entries[#entries + 1] = e end end
        local last = doc:getPageXPointer(total)
        if #entries >= 2 then
            for i, e in ipairs(entries) do
                spans[#spans + 1] = { e.xpointer, entries[i + 1] and entries[i + 1].xpointer or last, title = e.title }
            end
        else
            -- (no contents: ten even parts of its pages)
            local parts = math.min(10, math.max(1, total))
            for i = 1, parts do
                local p0 = math.floor((i - 1) * total / parts) + 1
                local p1 = math.floor(i * total / parts) + 1
                spans[#spans + 1] = { doc:getPageXPointer(p0), p1 <= total and doc:getPageXPointer(p1) or last }
            end
        end
        local share = math.floor(Cards.MAX_BOOK / #spans)
        local out, was, chapters = {}, 0, 0
        for _i, sp in ipairs(spans) do
            local t = doc:getTextFromXPointers(sp[1], sp[2])
            if type(t) == "string" and t:match("%S") then
                t = t:gsub("[ \t]+", " "):gsub("\n%s*\n+", "\n\n")
                was = was + #t
                chapters = chapters + 1
                local head = (type(sp.title) == "string" and sp.title:match("%S")) and ("[" .. sp.title .. "]\n") or ""
                out[#out + 1] = head .. cut(t, share)
            end
        end
        if #out == 0 then return nil end
        local text = table.concat(out, "\n\n")
        return { text = text, part = nil, cut = #text < was, chapters = chapters, whole = true }
    end)
    if ok then return res end
    Log.warn("flashcards: the book's text couldn't be read:", tostring(res))
    return nil
end

--- The contents' entry the page is in, and the next one at its level or
--- above: their places (xpointers), or nil (no contents with places).
function Cards.tocBounds(toc, page)
    local ok, a, b = pcall(function()
        if toc.fillToc then toc:fillToc() end
        local list = toc.toc
        if type(list) ~= "table" or #list == 0 then return nil end
        local at
        for i, e in ipairs(list) do
            if type(e.page) == "number" and e.page <= page and type(e.xpointer) == "string" then at = i end
        end
        if not at then return nil end
        local depth = list[at].depth or 1
        for j = at + 1, #list do
            local e = list[j]
            if (e.depth or 1) <= depth and type(e.xpointer) == "string" then return list[at].xpointer, e.xpointer end
        end
        return list[at].xpointer, nil
    end)
    if ok then return a, b end
    return nil
end

---------------------------------------------------------------- kept on the Kindle

function Cards.statePath()
    return require("datastorage"):getSettingsDir() .. "/gzreader_flashcards.lua"
end

function Cards.state()
    if Cards._state then return Cards._state end
    local LuaSettings = require("luasettings")
    local s = LuaSettings:open(Cards.statePath())
    Cards._settings = s
    Cards._state = { decks = s:readSetting("decks") or {}, boxes = s:readSetting("boxes") or {} }
    return Cards._state
end

function Cards.saveState()
    local st = Cards.state()
    if Cards._settings then
        Cards._settings:saveSetting("decks", st.decks)
        Cards._settings:saveSetting("boxes", st.boxes)
        Cards._settings:flush()
    end
end

--- Keep a deck: { title, part, book (its file), cards }.
function Cards.addDeck(deck)
    local st = Cards.state()
    deck.made = deck.made or os.time()
    table.insert(st.decks, deck)
    Cards.saveState()
end

--- Every card of the decks (of book `file` only, when given): { q, a, key, deck }.
function Cards.allCards(file)
    local out = {}
    for _i, d in ipairs(Cards.state().decks) do
        if not file or d.book == file then
            for _j, c in ipairs(d.cards or {}) do
                -- (a quiz question's own wrong answers: asked as multiple choice)
                out[#out + 1] = { q = c.q, a = c.a, note = c.note, kind = c.kind, key = Cards.cardKey(c), deck = d,
                    wrong = c.choices, answers = c.answers }
            end
        end
    end
    return out
end

--- Is a card due at `now`? (Never seen: yes.) Pure, given `boxes`.
function Cards.due(boxes, key, now)
    local b = boxes[key]
    if type(b) ~= "table" then return true end
    local days = Cards.DAYS[b.box or 1] or Cards.DAYS[#Cards.DAYS]
    return now - (b.seen or 0) >= days * 86400 - 3600 -- (an hour's slack: a quiz at the same time of day)
end

--- The cards to quiz now: the due ones, lowest box first, at most QUIZ_MAX. Pure, given `boxes`.
function Cards.dueCards(cards, boxes, now)
    local out = {}
    for _i, c in ipairs(cards) do if Cards.due(boxes, c.key, now) then out[#out + 1] = c end end
    table.sort(out, function(x, y)
        local bx, by = (boxes[x.key] or {}).box or 0, (boxes[y.key] or {}).box or 0
        if bx ~= by then return bx < by end
        return x.key < y.key
    end)
    while #out > Cards.QUIZ_MAX do table.remove(out) end
    return out
end

--- A card answered: up a box (Got it) or back to the first (Again). Pure, on `boxes`.
function Cards.answer(boxes, key, got, now)
    local b = type(boxes[key]) == "table" and boxes[key] or { box = 0 }
    b.box = got and math.min(#Cards.DAYS, (b.box or 0) + 1) or 1
    b.seen = now
    boxes[key] = b
    return b.box
end

---------------------------------------------------------------- making cards

--- Ask for cards from `text`; show them to check; Save keeps them on the
--- Kindle and as a note in Memos.
function Cards.make(plugin, ui, text, part, count, quiz, whole)
    local UIManager = require("ui/uimanager")
    local InfoMessage = require("ui/widget/infomessage")
    local AI = require("gzreader_ai")
    local props = ui.doc_props or {}
    local title = props.display_title or props.title
    local name = AI.name(AI.provider(plugin))
    count = math.max(1, math.min(count or Cards.COUNT, Cards.MAX_COUNT))
    local cards, seen, waiting, asked = {}, {}, nil, 0
    local function finish(why, answered)
        if waiting then UIManager:close(waiting); waiting = nil end
        if #cards == 0 then
            UIManager:show(InfoMessage:new{ text = answered and T(_("%1 didn't send any cards."), name)
                or T(_("%1 didn't answer: %2"), name, tostring(why or _("no answer"))) })
            return
        end
        Log.info("flashcards:", #cards, quiz and "quiz questions made" or "cards made", "of", count, whole and "(whole book)" or "")
        local deck = { title = title, part = whole and _("Whole book") or part, book = ui.document and ui.document.file, cards = cards, quiz = quiz or nil }
        Cards.preview(plugin, deck)
    end
    -- (asked BATCH at a time; each batch told the questions so far)
    local function ask()
        local want = math.min(Cards.BATCH, count - asked)
        asked = asked + want
        if waiting then UIManager:close(waiting) end
        local what = quiz and T(_("Asking %1 for quiz questions…"), name) or T(_("Asking %1 for flashcards…"), name)
        if count > Cards.BATCH then what = what .. "\n" .. T(_("%1 of %2 so far"), #cards, count) end
        waiting = require("gzreader_noticebar").message(InfoMessage, { text = what })
        UIManager:show(waiting)
        local avoid = {}
        for _i, c in ipairs(cards) do avoid[#avoid + 1] = c.q end
        AI.ask(plugin, Cards.question(title, props.authors, part, text, want, quiz, avoid, whole), function(answer, why)
            local got = answer and Cards.parse(answer) or {}
            local added = 0
            for _i, c in ipairs(got) do
                -- (a quiz: only the questions that came with wrong answers; none asked twice)
                local key = c.q:lower()
                if (not quiz or c.choices) and not seen[key] and #cards < count then
                    seen[key] = true
                    cards[#cards + 1] = c
                    added = added + 1
                end
            end
            if quiz and #got > 0 and added == 0 and #cards == 0 then
                -- (none came with wrong answers: kept as flashcards rather than nothing)
                for _i, c in ipairs(got) do if #cards < count then cards[#cards + 1] = c end end
            end
            if answer and added > 0 and asked < count then return ask() end
            finish(why, answer ~= nil)
        end)
    end
    ask()
end

--- The cards made, to check, on the same deck screen as a deck in the Notes tab
--- (gzreader_flashdeck.lua): flip through them, then Save or Cancel.
function Cards.preview(plugin, deck)
    local Deck = require("gzreader_flashdeck")
    local v
    local actions = {
        { text = _("Cancel"), fn = function() v:onClose() end },
        { text = _("Save"), primary = not deck.quiz, fn = function() v:onClose(); Cards.save(plugin, deck) end },
    }
    if deck.quiz then
        -- (a quiz just made: saved, then taken)
        actions[#actions + 1] = { text = _("Save and start"), primary = true, fn = function()
            v:onClose()
            Cards.save(plugin, deck)
            local cards = {}
            for _i, c in ipairs(Cards.allCards(deck.book)) do if c.deck == deck then cards[#cards + 1] = c end end
            Cards.quiz(cards, deck.title, plugin)
        end }
    end
    v = Deck.showCards(deck.cards, {
        title = deck.quiz and (#deck.cards == 1 and _("1 quiz question") or T(_("%1 quiz questions"), #deck.cards))
            or T(_("%1 flashcards"), #deck.cards),
        hint = _("An AI wrote these. They can be wrong."),
        actions = actions,
    })
    return v
end

--- Keep a deck on the Kindle, and as a note in Memos when it's connected.
--- Returns "memos" or "kindle".
function Cards.save(plugin, deck)
    local UIManager = require("ui/uimanager")
    local InfoMessage = require("ui/widget/infomessage")
    Cards.addDeck(deck)
    local memos = false
    local store = plugin.store and plugin.store.memos
    if type(store) == "table" and require("gzreader_memos"):new(store):isConnected() then
        local ok = pcall(function() require("gzreader_notes").addNote(plugin, Cards.noteText(deck), "PRIVATE") end)
        memos = ok
    end
    -- (in Memos: a quiz on its cards can be saved on that note, gzreader_flashdeck's Save to the deck)
    deck.memos = memos
    Cards.saveState()
    Log.info("flashcards: a deck of", #deck.cards, "kept", memos and "(and sent to Memos)" or "(on the Kindle only)")
    UIManager:show(InfoMessage:new{ timeout = 3,
        text = memos and T(_("%1 cards saved, and as a note in Memos (tagged #flashcards)."), #deck.cards)
            or T(_("%1 cards saved on this Kindle. (Connect Memos to keep them as notes too.)"), #deck.cards) })
    return memos and "memos" or "kindle"
end

--- Cards (`quiz`: multiple-choice questions) from the chapter you're in, `count` of them:
--- asked first, with how much goes.
function Cards.fromChapter(plugin, ui, count, quiz, whole)
    count = count or Cards.COUNT
    local UIManager = require("ui/uimanager")
    local InfoMessage = require("ui/widget/infomessage")
    local ch = whole and Cards.book(ui) or Cards.chapter(ui)
    if not ch then
        UIManager:show(InfoMessage:new{ text = _("This book's chapters can't be read as text here (a PDF or a comic). Select some text and use Flashcards (AI) in the selection menu instead."), timeout = 5 })
        return false
    end
    local AI = require("gzreader_ai")
    local words = select(2, ch.text:gsub("%S+", ""))
    local from = whole and _("the whole book") or (ch.part and ("“" .. ch.part .. "”") or _("this chapter"))
    local how = whole and (ch.cut and T(_(" (the start of each of its %1 chapters)"), ch.chapters) or "")
        or (ch.cut and _(" (its start: the chapter is longer)") or "")
    UIManager:show(require("ui/widget/confirmbox"):new{
        text = T(quiz and _("Make a quiz of %1 questions from %2?\n\nSent to %3: about %4 words of it%5, and the book's title and author.")
                or _("Make %1 flashcards from %2?\n\nSent to %3: about %4 words of it%5, and the book's title and author."),
            count, from, AI.name(AI.provider(plugin)), words, how)
            .. (count > Cards.BATCH and ("\n\n" .. T(_("Asked for %1 at a time."), Cards.BATCH)) or ""),
        ok_text = quiz and _("Make the quiz") or _("Make cards"),
        ok_callback = function() Cards.make(plugin, ui, ch.text, ch.part, count, quiz, whole) end,
    })
    return true
end

--- Cards from selected text (the selection menu).
function Cards.fromSelection(plugin, highlight, index)
    local text
    if type(highlight.selected_text) == "table" then text = highlight.selected_text.text end
    if not text and index then pcall(function() text = highlight.ui.annotation.annotations[index].text end) end
    if type(text) ~= "string" or not text:match("%S") then return false end
    local ui = highlight.ui
    pcall(function() highlight:onClose() end)
    local part
    pcall(function() part = ui.toc:getTocTitleByPage(ui.document:getCurrentPage()) end)
    Cards.make(plugin, ui, cut(text, Cards.MAX_SELECTION), part, Cards.COUNT_SELECTION)
    return true
end

---------------------------------------------------------------- the quiz

--- The review boxes' part of a quiz: each card answered moves up a box (Got it) or back
--- to the first (Again); kept when the quiz ends or stops.
function Cards.boxing()
    local st = Cards.state()
    return {
        on_mark = function(c, knew) if c.key then Cards.answer(st.boxes, c.key, knew, os.time()) end end,
        on_done = function(s)
            Cards.saveState()
            Log.info("flashcards: a quiz of", s.total, "cards,", s.right, "right first time")
        end,
    }
end

--- A quiz's result for each deck its cards came from (a book's quiz can mix decks), as the
--- Memos fork keeps one on a deck: { { deck, right, total, seconds, missed, questions } },
--- for the decks in Memos only (made while Memos was connected; older ones, not known, are
--- tried). `seconds` is shared out by cards. Pure, given the quiz's state.
function Cards.resultsByDeck(state)
    local by, order = {}, {}
    for _i, t in ipairs(state.queue or {}) do
        local c = t.card
        local d = c.deck
        if d and d.memos ~= false and not (by[d] and by[d].seen[t.id]) then
            if not by[d] then
                by[d] = { deck = d, total = 0, missed = {}, questions = {}, seen = {} }
                order[#order + 1] = by[d]
            end
            local r = by[d]
            r.seen[t.id] = true
            r.total = r.total + 1
            r.questions[#r.questions + 1] = c.q
        end
    end
    for _i, m in ipairs(state.missed or {}) do
        local r = m.card and m.card.deck and by[m.card.deck]
        if r then r.missed[#r.missed + 1] = m end
    end
    local all = state.total or 0
    for _i, r in ipairs(order) do
        r.right = r.total - #r.missed
        r.seconds = all > 0 and math.max(1, math.floor((state.seconds or 0) * r.total / all + 0.5)) or (state.seconds or 0)
        r.seen = nil
    end
    return order
end

--- Save to the deck for a book's quiz: each deck's result as a comment on its note in Memos,
--- queued. The note is found when the comments are sent, by its cards' questions
--- (Memos:findDeck), as the Kindle doesn't keep a note's name: one edited so a question
--- asked is gone, or deleted, gets none.
function Cards.saveTo(plugin)
    return {
        can = function(state)
            local store = plugin and plugin.store and plugin.store.memos
            if type(store) ~= "table" or not require("gzreader_memos"):new(store):isConnected() then return false end
            return #Cards.resultsByDeck(state) > 0
        end,
        label = function(state, done)
            local n = #Cards.resultsByDeck(state)
            if n > 1 then return done and T(_("Saved to Memos (%1 decks)"), n) or T(_("Save to Memos (%1 decks)"), n) end
            return done and _("Saved to Memos") or _("Save to Memos")
        end,
        save = function(state)
            local Deck = require("gzreader_flashdeck")
            local Notes = require("gzreader_notes")
            local list = Cards.resultsByDeck(state)
            for _i, r in ipairs(list) do
                Notes.enqueue(plugin, { op = "comment", questions = r.questions, content = Deck.resultMarkdown(r) })
            end
            pcall(Notes.sendSoon, plugin)
            Log.info("flashcards: a book quiz's results saved to", #list, "deck(s)")
            return #list > 0
        end,
    }
end

--- Quiz `cards` one at a time (a list from dueCards), on the same quiz screen as a deck in the
--- Notes tab (gzreader_flashdeck.lua): Show answer, then Again or Got it; a card's note
--- (why it's right) once answered; at the end the score and the cards missed.
function Cards.quiz(cards, title, plugin)
    local UIManager = require("ui/uimanager")
    local InfoMessage = require("ui/widget/infomessage")
    if #cards == 0 then
        UIManager:show(InfoMessage:new{ text = _("No cards are due. Come back tomorrow, or make some from a chapter."), timeout = 4 })
        return false
    end
    local b = Cards.boxing()
    require("gzreader_flashdeck").quiz(cards, { deck_name = title or _("Flashcards"), on_mark = b.on_mark, on_done = b.on_done,
        save_to = plugin and Cards.saveTo(plugin) or nil })
    return true
end

--- This book's cards on the deck screen: flip through them; Quiz me quizzes them all (and
--- moves them in the boxes as the review quiz does).
function Cards.browse(ui, cards, plugin)
    local props = ui.doc_props or {}
    local b = Cards.boxing()
    return require("gzreader_flashdeck").showCards(cards, { title = props.display_title or props.title or _("Flashcards"),
        on_mark = b.on_mark, on_done = b.on_done, save_to = plugin and Cards.saveTo(plugin) or nil })
end

---------------------------------------------------------------- where it's offered

function Cards.available(plugin)
    local ok, AI = pcall(require, "gzreader_ai")
    return ok and AI.ready(plugin) == true
end

Cards.MAKE_COUNTS = { 5, 10, 15, 20, 30, 40, 50 }

--- What to make from (this chapter or the whole book) and how many (5 to 50, or Other…: up to
--- MAX_COUNT), then done(count, whole). `quiz`: a quiz's questions. `last` (kept in
--- Cards.last_make): the choice before.
function Cards.makeSetup(quiz, chapter_name, done, last)
    local UIManager = require("ui/uimanager")
    last = last or Cards.last_make or {}
    local pick = { whole = last.whole == true, count = last.count or Cards.COUNT }
    local dialog
    local function again() UIManager:close(dialog); Cards.makeSetup(quiz, chapter_name, done, pick) end
    local function mark(on) return on and "\u{25C9}  " or "\u{25CB}  " end
    local rows = {
        { { text = mark(not pick.whole) .. (chapter_name and T(_("This chapter (%1)"), chapter_name) or _("This chapter")), align = "left",
            callback = function() if pick.whole then pick.whole = false; again() end end } },
        { { text = mark(pick.whole) .. _("The whole book"), align = "left",
            callback = function() if not pick.whole then pick.whole = true; again() end end } },
    }
    local row, listed = {}, false
    for _i, n in ipairs(Cards.MAKE_COUNTS) do
        if n == pick.count then listed = true end
        row[#row + 1] = { text = (n == pick.count and "\u{25C9} " or "") .. tostring(n), callback = function()
            if pick.count ~= n then pick.count = n; again() end
        end }
        if #row == 4 then rows[#rows + 1] = row; row = {} end
    end
    row[#row + 1] = { text = listed and _("Other…") or ("\u{25C9} " .. tostring(pick.count)), callback = function()
        UIManager:close(dialog)
        local InputDialog = require("ui/widget/inputdialog")
        local d
        d = InputDialog:new{ title = T(_("How many? (1–%1)"), Cards.MAX_COUNT), input = tostring(pick.count), input_type = "number",
            buttons = { { { text = _("Cancel"), id = "close", callback = function() UIManager:close(d); Cards.makeSetup(quiz, chapter_name, done, pick) end },
                { text = _("OK"), is_enter_default = true, callback = function()
                    local n = tonumber(d:getInputText())
                    UIManager:close(d)
                    if n then pick.count = math.max(1, math.min(Cards.MAX_COUNT, math.floor(n))) end
                    Cards.makeSetup(quiz, chapter_name, done, pick)
                end } } } }
        UIManager:show(d)
        d:onShowKeyboard()
    end }
    rows[#rows + 1] = row
    rows[#rows + 1] = { { text = _("Cancel"), callback = function() UIManager:close(dialog) end },
        { text = quiz and T(_("Make %1 questions"), pick.count) or T(_("Make %1 flashcards"), pick.count), callback = function()
            UIManager:close(dialog)
            Cards.last_make = { whole = pick.whole, count = pick.count }
            done(pick.count, pick.whole)
        end } }
    dialog = require("ui/widget/buttondialog"):new{ title = quiz and _("Make a new quiz") or _("Make new flashcards"), title_align = "center", buttons = rows }
    -- (keyboard Kindles: a letter for each)
    local keys = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if keys then pcall(keys, dialog) end
    UIManager:show(dialog)
    return dialog
end

--- Without an AI key: where to add one.
function Cards.needKey()
    local UIManager = require("ui/uimanager")
    UIManager:show(require("ui/widget/infomessage"):new{ timeout = 6,
        text = _("Making flashcards and quizzes needs an AI service. Add your key in Settings → Accounts and services → AI (Claude, or an OpenAI-style service). Only the book's text you choose (a chapter, or the start of each chapter) and its title and author are sent.") })
end

--- Make (`quiz`: a quiz of multiple-choice questions): from this chapter or the whole book,
--- and how many, then asked to confirm; without an AI key, where to add one.
function Cards.makeFrom(plugin, ui, quiz)
    if not Cards.available(plugin) then return Cards.needKey() end
    local name
    pcall(function() name = ui.toc:getTocTitleByPage(ui.document:getCurrentPage()) end)
    if type(name) ~= "string" or not name:match("%S") then name = nil end
    Cards.makeSetup(quiz, name, function(n, whole) Cards.fromChapter(plugin, ui, n, quiz, whole) end)
end

--- The quick panel's Flashcards in a book: make flashcards, make a quiz (each with how
--- many), quiz this book's, quiz all, see this book's.
function Cards.menu(plugin, ui)
    local UIManager = require("ui/uimanager")
    local now = os.time()
    local st = Cards.state()
    local file = ui.document and ui.document.file
    local here = Cards.dueCards(Cards.allCards(file), st.boxes, now)
    local all = Cards.dueCards(Cards.allCards(nil), st.boxes, now)
    local dialog
    local rows = {}
    -- (offered without an AI key too: tapped, they say where to add one)
    rows[#rows + 1] = { { text = _("Make new flashcards…"), align = "left", callback = function()
        UIManager:close(dialog); Cards.makeFrom(plugin, ui, false)
    end } }
    rows[#rows + 1] = { { text = _("Make a new quiz…"), align = "left", callback = function()
        UIManager:close(dialog); Cards.makeFrom(plugin, ui, true)
    end } }
    local props = ui.doc_props or {}
    local book_cards = Cards.allCards(file)
    rows[#rows + 1] = { { text = T(_("Quiz me on this book (%1 due)"), #here), align = "left", enabled = #here > 0, callback = function()
        UIManager:close(dialog); Cards.quiz(here, props.display_title or props.title, plugin)
    end } }
    rows[#rows + 1] = { { text = T(_("Quiz me on all my cards (%1 due)"), #all), align = "left", enabled = #all > 0, callback = function()
        UIManager:close(dialog); Cards.quiz(all, _("All my cards"), plugin)
    end } }
    rows[#rows + 1] = { { text = T(_("See this book's cards (%1)"), #book_cards), align = "left", enabled = #book_cards > 0, callback = function()
        UIManager:close(dialog); Cards.browse(ui, book_cards, plugin)
    end } }
    dialog = require("ui/widget/buttondialog"):new{ title = _("Flashcards"), title_align = "center", buttons = rows }
    UIManager:show(dialog)
    return dialog
end

--- The quick panel's tile in a book: with an AI key, or with cards to quiz.
function Cards.tile(plugin, ui)
    if type(ui) ~= "table" or not ui.document then return nil end
    if not Cards.available(plugin) and #Cards.allCards(nil) == 0 then return nil end
    return { id = "flashcards", icon = "flashcards", label = _("Flashcards"), run = function() Cards.menu(plugin, ui) end }
end

--- Flashcards (AI) in the selection menu (under More in ZenOS's row).
function Cards.register(plugin, ui)
    local highlight = type(ui) == "table" and ui.highlight
    if type(highlight) ~= "table" or type(highlight.addToHighlightDialog) ~= "function" then return false end
    highlight:addToHighlightDialog(Cards.KEY, function(this, index)
        return {
            text = _("Flashcards (AI)"),
            show_in_highlight_dialog_func = function() return Cards.available(plugin) end,
            callback = function() Cards.fromSelection(plugin, this, index) end,
        }
    end)
    return true
end

return Cards
