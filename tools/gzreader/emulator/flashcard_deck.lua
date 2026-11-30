-- A flashcard deck in the Notes tab (gzreader_flashdeck.lua): a #flashcards
-- note opens as a deck (the first card, turned over, the next one), More →
-- Show as a note, then Quiz me with the Memos fork's answer choices (a wrong
-- pick, the right one, the missed card again, the end), and with a stock
-- Memos (turned over by hand: Show answer, Again / Got it).
--   python3 -I demo/mock_memos.py 18090 --flashcards &
--   GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader run.sh flashcard_deck.lua <out>
-- (k3: the same with keys.) Checks go to <out>/flashcard-deck-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function plugin() local fm = require("apps/filemanager/filemanager").instance; return fm and fm.gzreader end
local function find(test) local st = UIM()._window_stack; for k = #st, 1, -1 do if test(st[k].widget) then return st[k].widget end end end
local function deck() return find(function(w) return w.gz_deck end) end
local function quiz() return find(function(w) return w.state and w.cards end) end
-- the quiz's setup (which cards, how many) and its Start quiz (N)
local function setup() return find(function(w) return w.title and tostring(w.title):find("^Quiz me") and w.buttons end) end
local function startSetup()
    local d = setup()
    if d then local row = d.buttons[#d.buttons]; row[1].callback() end
    return d ~= nil
end
local function texts(w, out)
    out = out or {}
    if type(w) ~= "table" then return out end
    if type(w.text) == "string" and (w.face or w.charlist) then out[#out + 1] = w.text end
    for _i, k in ipairs(w) do texts(k, out) end
    return out
end
local function shown(w)
    -- (the quiz is painted as a sheet of paper: what's written on it, and its buttons)
    if w and w.paper_items then
        local t = {}
        for _i, it in ipairs(w.paper_items) do if it.text then t[#t + 1] = it.text .. (it.mark and ("[" .. it.mark .. "]") or "") .. (it.strike and "[struck]" or "") end end
        for _i, b in ipairs(w.paper_buttons or {}) do t[#t + 1] = "<" .. b.text .. ">" end
        if w.paper_grade then t[#t + 1] = w.paper_grade.big .. " " .. w.paper_grade.small end
        return table.concat(t, "|")
    end
    return table.concat(texts(w and w[1]), "|")
end
local DECK = table.concat({
    "#flashcards", "**Flashcards: Spanish verbs** \u{00B7} Lesson 3", "",
    "<details>", "<summary>to eat</summary>", "", "comer", "", "> [!TIP]", "> Regular -er verbs end in -er.", "", "</details>", "",
    "<details>", "<summary>to drink</summary>", "", "beber", "", "</details>", "",
    "Q: to live", "A: vivir",
}, "\n")
local note
local keys = os.getenv("GZ_EMU_MODEL") == "k3"

add({ fn = function(E)
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    local p = plugin()
    p.store.memos = { server = "http://127.0.0.1:18090", token = "memos-test-token", prefix = "/api/v1", user = "Will" }
    note = require("gzreader_memos"):new(p.store.memos):create(DECK, "PRIVATE")
    check(note ~= nil, "a #flashcards note in Memos")
    require("gzreader_flashdeck").choicesPath = function() return "/tmp/gz-emu-flashcard-choices.lua" end
    os.remove("/tmp/gz-emu-flashcard-choices.lua")
    require("gzreader_notes").show(p)
end, after = 6 })
add({ shot = "0-board-compact", after = 1 })
add({ fn = function(E)
    local Notes = require("gzreader_notes")
    local m
    for _i, n in ipairs(Notes.notes or {}) do if n.name == note.name then m = n end end
    check(m ~= nil, "the note is on the board")
    local t = m and Notes.previewText(m) or ""
    E.say("sticky", t)
    check(not t:find("<details>", 1, true) and not t:find("<summary>", 1, true) and t:find("3 cards", 1, true) and t:find("to drink", 1, true),
        "its sticky note shows the deck (its name, 3 cards, the questions), not its Markdown")
    E.memo = m
    Notes.setView(plugin(), "display", "full")
end, after = 5 })
add({ shot = "0b-board-full", after = 1 })
add({ fn = function(E)
    local Notes = require("gzreader_notes")
    Notes.setView(plugin(), "display", "compact")
    Notes.showNote(plugin(), E.memo)
end, after = 4 })
add({ shot = "1-deck-question", after = 1 })
add({ fn = function(E)
    local v = deck()
    local t = shown(v)
    E.say("deck texts", t)
    check(v ~= nil and t:find("QUESTION", 1, true) and t:find("to eat", 1, true) and not t:find("comer", 1, true),
        "a tap on the note opens it as a deck: the first card's question")
    check(t:find("3 cards", 1, true) and t:find("Spanish verbs", 1, true), "the top bar names the deck and says 3 cards")
    check(t:find("\u{25CF} \u{25CB} \u{25CB}", 1, true), "three dots, the first filled")
    if keys then E.key("Press") else v:onFlip() end
end, after = 3 })
add({ shot = "2-deck-answer", after = 1 })
add({ fn = function(E)
    local t = shown(deck())
    check(t:find("ANSWER", 1, true) and t:find("comer", 1, true) and t:find("Tip", 1, true) and t:find("Regular -er verbs", 1, true)
        and not t:find("[!TIP]", 1, true), "turned over: its answer, and its note as a Tip (not \"> [!TIP]\")")
    if keys then E.key("Right") else deck():onSwipe(nil, { direction = "west" }) end
end, after = 3 })
add({ fn = function(E)
    local t = shown(deck())
    check(t:find("to drink", 1, true) and t:find("QUESTION", 1, true) and t:find("\u{25CB} \u{25CF} \u{25CB}", 1, true),
        "the next card, question side up")
    deck():onPrev(); deck():onPrev()
end, after = 3 })
add({ fn = function(E)
    check(shown(deck()):find("to live", 1, true), "back past the first: the last card (Q: / A: lines are cards too)")
    deck():onOptions()
end, after = 3 })
add({ shot = "3-deck-more", after = 1 })
add({ fn = function(E)
    local top = UIM()._window_stack[#UIM()._window_stack].widget
    local found
    for _i, row in ipairs(top.buttons or {}) do for _k, b in ipairs(row) do if b.text == "Show as a note" then found = b end end end
    check(found ~= nil, "More has Show as a note")
    if found then found.callback() end
end, after = 4 })
add({ shot = "4-as-note", after = 1 })
add({ fn = function(E)
    local v = find(function(w) return w.memo and w.picks and w.scroller end)
    check(v ~= nil and not v.gz_deck, "Show as a note: the note itself, its cards folded")
    if v then v:onClose() end
    deck():onQuiz()
end, after = 4 })
add({ shot = "4b-quiz-setup", after = 1 })
add({ fn = function(E)
    local t = shown(setup() or {})
    check(t:find("All cards (3)", 1, true) and t:find("Missed last time (0)", 1, true) and t:find("Start quiz (3)", 1, true),
        "Quiz me: the setup, which cards and how many (no saved quiz yet: all 3)")
    check(startSetup(), "Start quiz")
end, after = 6 })
add({ shot = "5-quiz-choices", after = 1 })
add({ fn = function(E)
    local q = quiz()
    check(q ~= nil and require("gzreader_flashdeck").Quiz.multipleChoice(q.state), "Quiz me: answers to choose from, written by the fork")
    local t = q.state.queue[1]
    E.first = t
    local wrong
    for i, o in ipairs(t.options) do if o ~= t.card.a then wrong = i break end end
    E.say("options", table.concat(t.options, " / "))
    check(#t.options == 4, "the right answer with three wrong ones")
    if keys then E.key(require("gzreader_flashdeck").KEYS[wrong]) else q:onPickIndex(wrong) end
end, after = 3 })
add({ shot = "6-quiz-wrong", after = 1 })
add({ fn = function(E)
    local q = quiz()
    local t = shown(q)
    E.say("quiz texts", t)
    check(t:find("[x]", 1, true) and t:find("[circle]", 1, true) and t:find(keys and "Press: next" or "<Next>", 1, true) and not t:find("Next card", 1, true),
        "a wrong pick: the red pen's ✗ over yours, a circle round the right answer, Next")
    local first = q.state.queue[q.state.at].card
    check(first.note == nil or t:find(first.note, 1, true), "…and the card's note once answered")
    check(#q.state.queue == 4, "the missed card will come round once more")
    if keys then E.key("Press") else q:onPress() end
end, after = 3 })
add({ fn = function(E)
    local q = quiz()
    for _k = 1, 3 do
        local t = q.state.queue[q.state.at]
        local right
        for i, o in ipairs(t.options) do if o == t.card.a then right = i end end
        q:onPickIndex(right)
        q:onPress()
    end
end, after = 3 })
add({ shot = "7-quiz-end", after = 1 })
add({ fn = function(E)
    local q = quiz()
    local t = shown(q)
    E.say("end texts", t)
    check(t:find("2/3 67%", 1, true) and t:find("MISSED \u{00B7} 1", 1, true),
        "the end: the grade circled (2 of 3, 67%), the cards missed")
    check(t:find("[struck]", 1, true) and t:find(keys and "S: save to Memos" or "<Save to Memos>", 1, true)
        and t:find(keys and "M: retake the missed" or "<Retake the 1 missed>", 1, true) and q:canSave(),
        "…your answer struck through and the right one; Retake the 1 missed, Save to Memos")
    q:onSave()
end, after = 8 })
add({ shot = "7b-quiz-saved", after = 1 })
add({ fn = function(E)
    local q = quiz()
    check(shown(q):find(keys and "Saved to Memos" or "<Saved to Memos>", 1, true), "Save to Memos: saved")
    local p = plugin()
    local list = require("gzreader_memos"):new(p.store.memos):comments(note.name)
    E.say("comments", list and #list, list and list[1] and list[1].content)
    check(list and #list == 1 and list[1].content:find("**Quiz \u{00B7} 2/3** (67%)", 1, true) and list[1].content:find("<summary>Missed 1</summary>", 1, true),
        "…as a comment on the note in Memos, in the fork's format")
    local Notes = require("gzreader_notes")
    local on_board = false
    for _i, n in ipairs(Notes.notes or {}) do if n.parent then on_board = true end end
    check(not on_board, "the comment isn't a note on the board")
    q:onMissed()
end, after = 3 })
add({ fn = function(E)
    local q = quiz()
    check(q.state.total == 1 and q:canSave(), "Quiz the 1 I missed: that card alone, and it can be saved too, as the fork's")
    q:onClose()
    -- a second quiz saved (a perfect one): the line of scores has two points
    require("gzreader_flashdeck").saveResult(plugin(), E.memo, { right = 3, total = 3, seconds = 42, missed = {} })
    local d = deck()
    d.results = require("gzreader_flashdeck").keptResults(E.memo.name)
    d:refresh()
end, after = 3 })
add({ shot = "7c-deck-scores", after = 1 })
add({ fn = function(E)
    local t = shown(deck())
    check(t:find("Last quiz 3 of 3", 1, true) and t:find("2 quizzes \u{00B7} best 100%", 1, true),
        "the deck: your last quiz, how many and the best")
    -- a stock Memos: no answer choices (and none kept for an edited deck)
    local Memos = require("gzreader_memos")
    Memos.flashcardChoices = function() return false, "lacks" end
    E.memo.content = E.memo.content .. "\n\nQ: to run\nA: correr"
    deck():refresh()
end, after = 3 })
add({ fn = function(E)
    check(shown(deck()):find("4 cards", 1, true), "an edited deck shows its new card")
    deck():onQuiz()
end, after = 3 })
add({ fn = function(E)
    local t = shown(setup() or {})
    check(t:find("All cards (4)", 1, true) and t:find("Missed last time (0)", 1, true), "the setup again: the deck's 4 cards (the last quiz missed none)")
    startSetup()
end, after = 4 })
add({ shot = "8-quiz-flip", after = 1 })
add({ fn = function(E)
    local q = quiz()
    check(q and not require("gzreader_flashdeck").Quiz.multipleChoice(q.state) and shown(q):find(keys and "Press: show answer" or "<Show answer>", 1, true),
        "with a stock Memos: turned over by hand")
    q:onPress()
end, after = 3 })
add({ shot = "9-quiz-flip-answer", after = 1 })
add({ fn = function(E)
    local q = quiz()
    check(shown(q):find(keys and "Again" or "<Got it>", 1, true) and #shown(q) > 0, "Show answer: the answer under the question, Again / Got it")
    q:onGotIt()
    check(q.state.at == 2 and q.state.right == 1, "Got it: counted, the next card")
    UIM():close(q)
end, after = 2 })
-- editing in line (the fork's PR #60): the deck editor
local function editor() return find(function(w) return w.gz_deck_editor end) end
local function edTexts(ed)
    local t = texts(ed and ed.body and ed.body[1])
    for _i, x in ipairs(texts(ed and ed.bar)) do t[#t + 1] = x end
    return table.concat(t, "|")
end
local function zoneOf(ed, key, nth)
    local n = 0
    for _i, z in ipairs(ed.zones) do
        if z.key_id == key then n = n + 1; if n == (nth or 1) then return z end end
    end
end
add({ fn = function(E)
    deck():onEdit(1)
end, after = 3 })
add({ shot = "10-deck-editor", after = 1 })
add({ fn = function(E)
    local ed = editor()
    local t = edTexts(ed)
    E.say("editor", t)
    check(ed ~= nil and t:find("Edit deck", 1, true) and t:find("to eat", 1, true) and t:find("comer", 1, true) and t:find("Regular", 1, true)
        and t:find("Flashcard", 1, true) and t:find("Multiple choice", 1, true) and t:find("+ Add question", 1, true),
        "Edit: the deck in line, each card as the fork's card editor")
    local z = zoneOf(ed, "question:")
    ed:run(z.fn)
end, after = 3 })
add({ shot = "10b-typing", after = 1 })
add({ fn = function(E)
    local ed = editor()
    check(ed.input ~= nil and ed.input:getText() == "to eat" and ed.active.key == "question", "a field tapped: typed into where it is")
    ed.input:setText("to eat (a meal)")
    ed:commit(true)
    check(ed.active and ed.active.key == "answer", "Enter: on to the answer")
    ed:commit()
    ed:addCard(1, true)
end, after = 3 })
add({ fn = function(E)
    local ed = editor()
    check(ed.active and ed.active.pos == 2 and ed.active.key == "question", "+ Add question: a new question after the card, its question to type")
    for _i, w in ipairs({ "Which are -er verbs?", "comer", "beber", "vivir" }) do
        if ed.input then ed.input:setText(w); ed:commit(true) end
    end
    local tick = zoneOf(ed, "tick:2")
    if tick then ed:run(tick.fn) end
end, after = 3 })
add({ shot = "10c-question", after = 1 })
add({ fn = function(E)
    local ed = editor()
    local e = ed.doc.entries[2]
    check(e.ec.options[2].right and e.ec.options[2].text == "beber" and e.ec.options[3].text == "vivir", "its answers typed, the second ticked right too")
    ed:onPagePrev()
end, after = 3 })
add({ shot = "10d-heading", after = 1 })
add({ fn = function(E)
    local ed = editor()
    local t = edTexts(ed)
    check(ed.first == 0 and t:find("Spanish verbs", 1, true) and t:find("Lesson 3", 1, true) and t:find("#flashcards", 1, true),
        "\u{2039}: the deck's heading, its name, part and tags to edit")
    ed:onUpdate()
end, after = 4 })
add({ fn = function(E)
    local v = deck()
    check(shown(v):find("5 cards", 1, true) and not editor(), "Update: the editor closed, the deck has its new question")
    check(E.memo.content:find("- [x] beber", 1, true) and E.memo.content:find("- [ ] vivir", 1, true)
        and E.memo.content:find("<summary>to eat (a meal)</summary>", 1, true), "…saved to the note: the question changed, the new one as a task list")
    local Deck = require("gzreader_flashdeck")
    local c
    for _i, x in ipairs(Deck.split(E.memo.content).cards) do if x.q == "Which are -er verbs?" then c = x end end
    local cards = Deck.withChoices({ c }, {})
    Deck.quiz(cards, { deck_name = "Spanish verbs" })
end, after = 3 })
add({ shot = "11-quiz-several", after = 1 })
add({ fn = function(E)
    local q = quiz()
    local t = shown(q)
    check(t:find("Choose all 2 right answers", 1, true) and t:find(keys and "check" or "<Check>", 1, true), "several right answers: tick them all, then Check")
    local turn = require("gzreader_flashdeck").Quiz.turn(q.state)
    for i, o in ipairs(turn.options) do if o ~= "vivir" then q:onPickIndex(i) end end
    q:onCheck()
    check(q.state.right == 1, "both ticked and checked: right")
end, after = 3 })
add({ shot = "12-quiz-several-checked", after = 1 })
add({ fn = function(E)
    local f = io.open(E.out .. "/flashcard-deck-checks.txt", "w")
    f:write(table.concat(lines, "\n") .. "\n"); f:close()
end, after = 2 })
return s
