-- Flashcards (gzreader_flashcards.lua): a book (GZ_EMU_BOOK), this chapter's
-- text as it would be sent, cards made (the AI service's answer stood in
-- for), checked on the Notes tab's deck screen and saved (its Why: line a
-- callout in the note), then the quiz on the same quiz screen: a card, its
-- answer and note, Got it; then See this book's cards.
--   GZ_EMU_MODEL=scribe GZ_EMU_BOOK=<epub> GZ_EMU_TREE=<tree>/koreader run.sh flashcards.lua <out>
-- Checks go to <out>/flashcards-checks.txt.
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function reader() return require("apps/reader/readerui").instance end
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function press(w, text)
    for _i, row in ipairs(w and (w.buttons_table or w.buttons) or {}) do
        for _k, b in ipairs(row) do if b.text == text then b.callback(); return true end end
    end
    return false
end
add({ fn = function()
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    require("apps/reader/readerui"):showReader(os.getenv("GZ_EMU_BOOK"))
end, after = 14 })
add({ fn = function() reader():handleEvent(require("ui/event"):new("GotoPage", 4)) end, after = 3 })
add({ fn = function(E)
    local Cards = require("gzreader_flashcards")
    Cards.statePath = function() return "/tmp/gz-emu-flashcards.lua" end
    os.remove("/tmp/gz-emu-flashcards.lua")
    require("gzreader_ai").settings(reader().gzreader).claude.key = "sk-example"
    local ch = Cards.chapter(reader())
    E.say("chapter:", tostring(ch and ch.part), tostring(ch and #ch.text), "bytes;", tostring(ch and (ch.text:sub(1, 80):gsub("\n", " / "))))
    local whole = Cards.book(reader())
    E.say("book:", tostring(whole and whole.chapters), "chapters,", tostring(whole and #whole.text), "bytes")
    check(whole ~= nil and whole.whole and #whole.text > 200 and #whole.text <= Cards.MAX_BOOK + 200, "the whole book's text, read from the book (" .. tostring(whole and whole.chapters) .. " parts)")
    check(ch ~= nil and #ch.text > 200, "this chapter's text, read from the book (" .. tostring(ch and #ch.text) .. " bytes, " .. tostring(ch and ch.part) .. ")")
    local tile
    for _i, t in ipairs(require("gzreader_panel").bookTiles(reader().gzreader, reader())) do if t.id == "flashcards" then tile = t end end
    check(tile ~= nil, "the quick panel has Flashcards")
    require("gzreader_ai").ask = function(_p, q, cb)
        cb("Q: In which month does the poem begin?\nA: April.\nWhy: Its first words are April is the cruellest month.\n\nQ: Who says she is no Russian?\nA: Marie.")
    end
    tile.run()
end, after = 3 })
add({ shot = "cards-0-menu" })
add({ fn = function(E)
    local w = top()
    check(press(w, "Make new flashcards\u{2026}"), "the tile: Make new flashcards…")
end, after = 3 })
add({ shot = "cards-0b-how-many" })
add({ fn = function(E)
    local w = top()
    check(w and w.title == "Make new flashcards" and press(w, "\u{25CB}  The whole book") ~= nil, "…this chapter or the whole book, and how many")
end, after = 3 })
add({ shot = "cards-0c-whole-book" })
add({ fn = function(E)
    local w = top()
    press(w, "\u{25CB}  This chapter (Page 1)")
end, after = 3 })
add({ fn = function(E)
    press(top(), "Make 10 flashcards")
end, after = 3 })
add({ shot = "cards-1-confirm" })
add({ fn = function(E)
    local w = top()
    check(w and w.ok_callback ~= nil, "Make cards: asked first")
    if w then UIM():close(w); w.ok_callback() end
end, after = 3 })
add({ shot = "cards-2-preview" })
add({ fn = function(E)
    local w = top()
    check(w and w.gz_deck and w.actions and w.actions[2].text == "Save" and #w.deck.cards == 2 and w.deck.cards[1].note,
        "the cards to check on the deck screen (the first with its note), then Save")
    w:onFlip()
end, after = 2 })
add({ shot = "cards-2b-preview-answer" })
add({ fn = function(E)
    local w = top()
    local Notes = require("gzreader_notes")
    local made
    Notes.addNote = function(_p, content) made = content end
    require("gzreader_memos").isConnected = function() return true end
    local p = reader().gzreader
    p.store.memos = p.store.memos or { server = "http://127.0.0.1:18090", token = "memos-test-token" }
    w.actions[2].fn()
    E.say("note", tostring(made))
    check(made and made:find("April.\n\n> [!NOTE]\n> Its first words", 1, true), "Save: the note in Memos has the Why as a callout under the answer")
    -- (the note as it would be in Memos: the stand-in Memos keeps it, for Save to the deck later)
    E.deck_note = made and require("gzreader_memos"):new(p.store.memos):create(made, "PRIVATE")
end, after = 4 })
add({ fn = function(E)
    local Cards = require("gzreader_flashcards")
    check(#Cards.allCards(reader().document.file) == 2, "the deck kept for this book")
    Cards.quiz(Cards.dueCards(Cards.allCards(nil), Cards.state().boxes, os.time()), "Smoke Test", reader().gzreader)
end, after = 3 })
add({ shot = "cards-3-question" })
add({ fn = function(E)
    check(top() and top().state ~= nil, "Quiz me: the Notes tab's quiz screen")
    top():onPress()
end, after = 3 })
add({ shot = "cards-4-answer" })
add({ fn = function(E)
    check(top().state.revealed, "Show answer")
    top():onGotIt()
    local Cards = require("gzreader_flashcards")
    local n = 0
    for _k, b in pairs(Cards.state().boxes) do if b.box == 1 then n = n + 1 end end
    check(n == 1, "Got it: the card up a box")
    top():onPress(); top():onGotIt()
end, after = 3 })
add({ shot = "cards-4b-end" })
add({ fn = function(E)
    local q = top()
    check(q.state.at > #q.state.queue and q:canSave() and q:saveLabel() == "Save to Memos", "the end: Save to Memos (the book's deck is in Memos)")
    q:onSave()
end, after = 8 })
add({ fn = function(E)
    local q = top()
    local p = reader().gzreader
    local list = E.deck_note and require("gzreader_memos"):new(p.store.memos):comments(E.deck_note.name)
    E.say("book quiz comments", list and #list, list and list[1] and list[1].content)
    check(q.saved and list and #list == 1 and list[1].content:find("**Quiz \u{00B7} 2/2** (100%)", 1, true),
        "…saved as a comment on its note in Memos (found by its questions)")
    top():onClose()
    local Cards = require("gzreader_flashcards")
    Cards.browse(reader(), Cards.allCards(reader().document.file), reader().gzreader)
end, after = 3 })
add({ shot = "cards-5-browse" })
add({ fn = function(E)
    local w = top()
    check(w and w.gz_deck and not w.memo and #w.deck.cards == 2, "See this book's cards: the deck screen")
    w:onClose()
    -- a quiz made from the chapter: how many, then multiple-choice questions to check, Save and start
    require("gzreader_ai").ask = function(_p, q, cb)
        E.quiz_asked = q
        cb("Q: Which month does the poem call the cruellest?\nA: April\nWrong: March | May | June\nWhy: Its first words say so.\n\n"
            .. "Q: Who says she is no Russian?\nA: Marie\nWrong: Madame Sosostris | Stetson | Lil\nWhy: She speaks in the first part.")
    end
    local tile
    for _i, t in ipairs(require("gzreader_panel").bookTiles(reader().gzreader, reader())) do if t.id == "flashcards" then tile = t end end
    tile.run()
end, after = 3 })
add({ fn = function(E)
    press(top(), "Make a new quiz\u{2026}")
end, after = 3 })
add({ fn = function(E)
    local w = top()
    check(w and w.title == "Make a new quiz", "Make a new quiz…: where from and how many")
    press(w, "5")
end, after = 3 })
add({ fn = function(E)
    press(top(), "Make 5 questions")
end, after = 3 })
add({ fn = function(E)
    local w = top()
    check(w and w.ok_callback and tostring(w.text):find("Make a quiz of 5 questions", 1, true), "…asked first")
    if w then UIM():close(w); w.ok_callback() end
end, after = 3 })
add({ shot = "cards-6-quiz-preview" })
add({ fn = function(E)
    local w = top()
    check(E.quiz_asked and E.quiz_asked.what == "quiz" and w and w.gz_deck and #w.deck.cards == 2 and w.actions[3].text == "Save and start",
        "the questions to check: Cancel, Save, Save and start")
    w.actions[3].fn()
end, after = 4 })
add({ shot = "cards-7-quiz" })
add({ fn = function(E)
    local q = top()
    check(q and q.state and require("gzreader_flashdeck").Quiz.multipleChoice(q.state) and #require("gzreader_flashdeck").Quiz.turn(q.state).options == 4,
        "Save and start: the quiz, multiple choice with its own wrong answers")
    local f = io.open(E.out .. "/flashcards-checks.txt", "w")
    f:write(table.concat(lines, "\n") .. "\n"); f:close()
end, after = 2 })
return s
