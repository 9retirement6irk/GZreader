--[[--
Explain: in a book, the menu that comes up when text is selected has a
question mark. It sends the selected text to the AI service set up in
Settings → Accounts and services → AI (gzreader_ai.lua) and asks for it to
be explained to the reader; the answer shows in a window over the book.

- The button is there only when an AI key is set up.
- Sent: the selected text (its first Explain.MAX bytes) and the book's
  title and author, so that a name or a phrase is explained as it's meant
  in this book. Nothing else of the book, nothing about the reader.
- Nothing asked or answered is kept or logged (the log says that something
  was asked, how big, and how long the answer took: AI.ask).

The answer's window has Ask…, Simpler, Summarize and Translate… under it:
each asks about the same selection again, with the conversation so far sent
along, and the window then shows the new answer first. With a key set up the
selection menu's Translate opens a list of languages and the translation
comes from the AI service (Google Translate, as before, is the list's last
row). With Dictionary with AI on (Settings → Accounts and services → AI;
on unless turned off), the menu's Dictionary asks the service too: the word
or phrase and the sentence it's in (from the words either side), and the
answer's window has Built-in dictionary for the dictionaries on the Kindle.
The conversation is gone when its window closes, unless an answer
was kept: Save as a note on this text makes the selection a highlight with
the answer as its note (on an existing highlight it's added to its note),
which GZreader's highlight sync then sends to the book server.

The button is registered with KOReader's own selection menu
(ReaderHighlight:addToHighlightDialog, key "gz_explain"); ZenOS's icon row
(modules/reader/patches/highlight_menu.lua) shows it as the question mark.
]]

local _ = require("gettext")
local T = require("ffi/util").template

local Explain = {
    KEY = "12_gz_explain",
    MAX = 3000,       -- bytes of the selection sent
    MAX_TOKENS = 500, -- (an answer of about 150 words, with room)
    MAX_LONG_TOKENS = 1500, -- (a translation or a simpler version of a long selection)
    KEEP = 4,         -- exchanges sent back with a follow-up, beside the first
    TRANSLATE_KEY = "13_gz_translate",
    DICTIONARY_KEY = "14_gz_dictionary",
    CONTEXT_MAX = 600, -- bytes of the sentence round a word that's defined
    CONTEXT_WORDS = 40, -- words looked at either side for it
    -- languages offered for a translation (their names in English: sent as they are)
    LANGUAGES = { "English", "Spanish", "French", "German", "Italian", "Portuguese", "Dutch", "Polish", "Turkish", "Russian",
        "Arabic", "Hindi", "Chinese", "Japanese", "Korean" },
}

--- `text` cut to at most `max` bytes, never inside a UTF-8 character.
function Explain.cut(text, max)
    max = max or Explain.MAX
    if #text <= max then return text end
    local n = max
    while n > 0 and text:byte(n + 1) and text:byte(n + 1) >= 0x80 and text:byte(n + 1) < 0xC0 do n = n - 1 end
    return text:sub(1, n)
end

--[[ What the service is told for every question here: who it's helping,
how to write for an e-reader's text window, and never to give away what
comes later in the book. What to do with the selection goes with each
question (Explain.INSTRUCTIONS), so one conversation can explain, then put
it more simply, then translate. ]]
Explain.SYSTEM = "You help someone who is reading a book on an e-reader. They selected some text in it and ask you about it. "
    .. "Do not reveal anything that happens later in the book. "
    .. "Write plain text with no Markdown, no headings and no lists. Be brief: the answer is read on a small screen."

--- What each action asks for (the words sent). `translate` takes the language's name.
Explain.INSTRUCTIONS = {
    explain = "Explain it to me plainly. If it is a single word, a name or a short phrase, say what it means or who or what it is, as it is meant in this passage. "
        .. "If it is a sentence or a longer passage, say what it is saying and give any background needed to understand it. "
        .. "Keep it under 150 words. Answer in the language of the selected text.",
    simplify = "Say the selected text again in simpler words, keeping everything it says, in the language of the selected text. Give only the simpler version.",
    summarize = "Summarize the selected text in a few sentences, in the language of the selected text.",
    translate = "Translate the selected text into %s. Give only the translation.",
    define = "Define the selected word or phrase as it is used here. Start with the word, how it is said and what part of speech it is, "
        .. "then its meaning here in one or two sentences. Then, briefly, other common meanings if it has them, a few synonyms, and where the word comes from. "
        .. "Keep it under 120 words. Answer in the language of the selected text.",
}

--- What an action is called on its button and over its answer.
function Explain.label(action, arg)
    if action == "explain" then return _("Explain") end
    if action == "simplify" then return _("Simpler") end
    if action == "summarize" then return _("Summarize") end
    if action == "translate" then return T(_("Into %1"), tostring(arg or "")) end
    if action == "define" then return _("Definition") end
    return (tostring(arg or ""):gsub("^%s+", ""):gsub("%s+$", "")) -- (a question typed: itself)
end

--- The words sent for `action` ("explain", "simplify", "summarize",
--- "translate" with `arg` the language, "ask" with `arg` the question typed).
function Explain.instruction(action, arg)
    if action == "translate" then return string.format(Explain.INSTRUCTIONS.translate, tostring(arg or "English")) end
    if action == "ask" then return (tostring(arg or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
    return Explain.INSTRUCTIONS[action] or Explain.INSTRUCTIONS.explain
end

--- How long an answer may be: a translation or a simpler version is as long
--- as the selection, the rest about 150 words.
function Explain.maxTokens(action, selected)
    if action == "translate" or action == "simplify" then
        return math.max(Explain.MAX_TOKENS, math.min(Explain.MAX_LONG_TOKENS, math.floor(#tostring(selected or "") / 2)))
    end
    return Explain.MAX_TOKENS
end

--- The first question of a conversation: { system, text, max_tokens, what }.
--- `title`, `authors`: the book's, when known. Pure.
function Explain.question(selected, title, authors, action, arg, context)
    action = action or "explain"
    selected = Explain.cut((tostring(selected or ""):gsub("^%s+", ""):gsub("%s+$", "")))
    local from = ""
    if type(title) == "string" and title:match("%S") then
        from = (type(authors) == "string" and authors:match("%S")) and T("\"%1\" by %2", title, (authors:gsub("\n", ", "))) or T("\"%1\"", title)
    end
    -- (the sentence round the selection, for a definition as it's meant there)
    local around = ""
    if type(context) == "string" and context:match("%S") and context ~= selected then
        around = "The sentence it is in:\n" .. Explain.cut((context:gsub("^%s+", ""):gsub("%s+$", "")), Explain.CONTEXT_MAX) .. "\n\n"
    end
    local text = (from ~= "" and ("The book: " .. from .. "\n\n") or "") .. around .. "The selected text:\n" .. selected
        .. "\n\n" .. Explain.instruction(action, arg)
    return { system = Explain.SYSTEM, text = text, max_tokens = Explain.maxTokens(action, selected), what = action == "explain" and "explain" or ("explain " .. action) }
end

--[[ A conversation about one selection, kept only while its window is open:
{ selected, first = the first question's text, turns = { { action, arg,
label, sent = the words sent (nil for the first), answer } } }. ]]
function Explain.newChat(selected, title, authors, context)
    return { selected = selected, title = title, authors = authors, context = context, turns = {} }
end

--- The question to send for the conversation's next turn (`action`, `arg`):
--- the turns so far go along as `history` ({ role, text } each), so "put
--- that more simply" means the answer just given. Pure.
function Explain.next(chat, action, arg)
    local q = Explain.question(chat.selected, chat.title, chat.authors, action, arg, chat.context)
    if #chat.turns == 0 then return q end
    local first = chat.turns[1]
    local history = { { role = "user", text = Explain.question(chat.selected, chat.title, chat.authors, first.action, first.arg, chat.context).text },
        { role = "assistant", text = first.answer } }
    for k = 2, #chat.turns do
        history[#history + 1] = { role = "user", text = chat.turns[k].sent }
        history[#history + 1] = { role = "assistant", text = chat.turns[k].answer }
    end
    -- (only the newest Explain.KEEP exchanges, and always the first: the selection is in it)
    while #history > 2 + 2 * Explain.KEEP do table.remove(history, 3); table.remove(history, 3) end
    local sent = Explain.instruction(action, arg)
    return { system = Explain.SYSTEM, history = history, text = sent, max_tokens = Explain.maxTokens(action, chat.selected), what = "explain follow-up" }, sent
end

--- The conversation as the window shows it: the selection, the newest
--- answer under what was asked, then the earlier ones. Pure.
function Explain.render(chat)
    local shown = Explain.cut(chat.selected, 200)
    local out = { "\u{201C}" .. shown .. (#shown < #chat.selected and "\u{2026}" or "") .. "\u{201D}" }
    for k = #chat.turns, 1, -1 do
        local t = chat.turns[k]
        if k == #chat.turns - 1 then out[#out + 1] = "\u{2014} " .. _("Earlier") .. " \u{2014}" end
        out[#out + 1] = "\u{25B8} " .. t.label .. "\n" .. t.answer
    end
    out[#out + 1] = _("An AI wrote this. It can be wrong.")
    return table.concat(out, "\n\n")
end

--- The button shows when an AI key is set up.
function Explain.available(plugin)
    local ok, AI = pcall(require, "gzreader_ai")
    return ok and AI.ready(plugin) == true
end

--- The text to explain: the new selection's, or an existing highlight's (`index`).
function Explain.selection(highlight, index)
    if type(highlight.selected_text) == "table" and type(highlight.selected_text.text) == "string" then
        return highlight.selected_text.text
    end
    local ok, text = pcall(function() return highlight.ui.annotation.annotations[index].text end)
    return ok and type(text) == "string" and text or nil
end

--- Ask the conversation's next question and show it with the answer.
function Explain.ask(plugin, chat, action, arg)
    local UIManager = require("ui/uimanager")
    local InfoMessage = require("ui/widget/infomessage")
    local AI = require("gzreader_ai")
    local q, sent = Explain.next(chat, action, arg)
    local name = AI.name(AI.provider(plugin))
    local waiting = require("gzreader_noticebar").message(InfoMessage, { text = action == "explain" and T(_("Asking %1 to explain…"), name) or T(_("Asking %1…"), name) })
    UIManager:show(waiting)
    AI.ask(plugin, q, function(answer, why)
        UIManager:close(waiting)
        if not answer or not answer:match("%S") then
            UIManager:show(InfoMessage:new{ text = action == "explain" and #chat.turns == 0
                and T(_("%1 couldn't explain it: %2"), name, tostring(why or _("no answer")))
                or T(_("%1 didn't answer: %2"), name, tostring(why or _("no answer"))) })
            if #chat.turns > 0 then Explain.show(plugin, chat) end -- (the conversation so far is still there)
            return
        end
        chat.turns[#chat.turns + 1] = { action = action, arg = arg, label = Explain.label(action, arg), sent = sent, answer = answer }
        Explain.show(plugin, chat)
    end)
    return true
end

--- The conversation's window: what was asked and answered, and under it
--- Ask…, Simpler, Summarize, Translate… for the next question.
function Explain.show(plugin, chat)
    local UIManager = require("ui/uimanager")
    local AI = require("gzreader_ai")
    local viewer
    local function again(action, arg)
        UIManager:close(viewer)
        Explain.ask(plugin, chat, action, arg)
    end
    local rows = { {
        { text = _("Ask…"), callback = function()
            Explain.typeQuestion(function(typed) again("ask", typed) end)
        end },
        { text = _("Simpler"), callback = function() again("simplify") end },
        { text = _("Summarize"), callback = function() again("summarize") end },
        { text = _("Translate…"), callback = function()
            Explain.languageMenu(plugin, function(lang) again("translate", lang) end)
        end },
    } }
    for _i, row in ipairs(Explain.extraRows(plugin, chat, function() return viewer end)) do rows[#rows + 1] = row end
    if chat.lookup then
        -- (a definition: the reader's own dictionaries one tap away)
        rows[#rows + 1] = { { text = _("Built-in dictionary"), callback = function()
            UIManager:close(viewer)
            chat.lookup()
        end } }
    end
    rows[#rows + 1] = { { text = _("Close"), callback = function() UIManager:close(viewer) end } }
    local first = chat.turns[1]
    viewer = require("ui/widget/textviewer"):new{
        title = (first and first.action == "explain" and #chat.turns == 1) and T(_("Explained by %1"), AI.name(AI.provider(plugin)))
            or (first and first.action == "define" and #chat.turns == 1) and T(_("Defined by %1"), AI.name(AI.provider(plugin)))
            or T(_("Answered by %1"), AI.name(AI.provider(plugin))),
        text = Explain.render(chat),
        buttons_table = rows,
        add_default_buttons = false,
    }
    UIManager:show(viewer)
    return viewer
end

--- More rows of buttons for the conversation's window: Save as note, when
--- the selection can still be highlighted (or was a highlight already).
--- get_viewer(): the window, to show it again with the button changed.
function Explain.extraRows(plugin, chat, get_viewer)
    if not Explain.canSave(chat) then return {} end
    local saved = chat.saved_turn == #chat.turns
    return { { {
        text = saved and _("Saved as its note") or (chat.item and _("Add to the highlight's note") or _("Save as a note on this text")),
        enabled = not saved,
        callback = function()
            local UIManager = require("ui/uimanager")
            local InfoMessage = require("ui/widget/infomessage")
            local ok, done = pcall(Explain.saveNote, plugin, chat)
            if not ok or not done then
                UIManager:show(InfoMessage:new{ text = _("The note couldn't be saved.") })
                return
            end
            UIManager:close(get_viewer())
            Explain.show(plugin, chat)
            UIManager:show(InfoMessage:new{ text = _("Saved. It's the note on the highlighted text, and syncs with your highlights."), timeout = 3 })
        end,
    } } }
end

--- Can this conversation's answer be kept as a note? (It began on a
--- selection that has its place in the book, or on a highlight still there.)
function Explain.canSave(chat)
    if #chat.turns == 0 or type(chat.highlight) ~= "table" then return false end
    if chat.item then return true end
    return type(chat.sel) == "table" and chat.sel.pos0 ~= nil and chat.sel.pos1 ~= nil and type(chat.highlight.saveHighlight) == "function"
end

--- The note's text: the newest answer (under the question, when one was
--- typed), and a line saying an AI wrote it. Pure.
function Explain.noteText(chat, name)
    local t = chat.turns[#chat.turns]
    if not t then return nil end
    local head = t.action == "ask" and (t.label .. "\n") or (t.action ~= "explain" and (t.label .. ": ") or "")
    return head .. t.answer .. "\n\u{2014} " .. T(_("%1 (AI)"), tostring(name or "AI"))
end

--[[ Keep the newest answer as a note in the book:
- on a new selection, the selection becomes a highlight with the answer as
  its note (KOReader's own saveHighlight, the note riding on the selection);
- on a highlight (the one the conversation began on, or the one just made),
  the answer is added under the note it has.
KOReader is told (AnnotationsModified), so GZreader's highlight sync sends it
to the book server like any note. True when saved. ]]
function Explain.saveNote(plugin, chat)
    if not Explain.canSave(chat) then return false end
    local Event = require("ui/event")
    local AI = require("gzreader_ai")
    local h = chat.highlight
    local text = Explain.noteText(chat, AI.name(AI.provider(plugin)))
    if not text then return false end
    if chat.item then
        -- (still in the book? it may have been deleted meanwhile)
        local there = false
        for _i, a in ipairs(h.ui.annotation.annotations) do if a == chat.item then there = true break end end
        if not there then return false end
        local had = type(chat.item.note) == "string" and chat.item.note ~= "" and chat.item.note or nil
        chat.item.note = had and (had .. "\n\n" .. text) or text
        pcall(function() h:writePdfAnnotation("content", chat.item, chat.item.note) end)
        h.ui:handleEvent(Event:new("AnnotationsModified", had and { chat.item } or { chat.item, nb_highlights_added = -1, nb_notes_added = 1 }))
    else
        local sel = chat.sel
        sel.note = text
        if h.view and h.view.highlight and not h.view.highlight.saved_color then
            h.view.highlight.saved_color = G_reader_settings:readSetting("highlight_color") or h._fallback_color
        end
        h.selected_text = sel
        local index = h:saveHighlight(false)
        h.selected_text = nil
        if not index then sel.note = nil; return false end
        chat.item, chat.sel = h.ui.annotation.annotations[index], nil
        -- (saveHighlight counted a highlight: it's a note)
        h.ui:handleEvent(Event:new("AnnotationsModified", { chat.item, nb_highlights_added = -1, nb_notes_added = 1 }))
        pcall(function() require("ui/uimanager"):setDirty(h.dialog, "ui") end)
    end
    chat.saved_turn = #chat.turns
    require("gzreader_log").info("explain: an answer kept as a note")
    return true
end

--- A box to type a question in; on_done(text) when there's one.
function Explain.typeQuestion(on_done)
    local UIManager = require("ui/uimanager")
    local InputDialog = require("ui/widget/inputdialog")
    local box
    box = InputDialog:new{
        title = _("Ask about the selected text"),
        input_hint = _("Your question"),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(box) end },
            { text = _("Ask"), is_enter_default = true, callback = function()
                local typed = box:getInputText()
                if type(typed) ~= "string" or not typed:match("%S") then return end
                UIManager:close(box)
                on_done(typed)
            end },
        } },
    }
    UIManager:show(box)
    if box.onShowKeyboard then box:onShowKeyboard() end
    return box
end

--- The language translations go into unless another is picked: the one
--- picked last, else GZreader's own language, else English.
function Explain.language()
    local saved = G_reader_settings:readSetting("gzreader_ai_translate_to")
    if type(saved) == "string" and saved ~= "" then return saved end
    local code = tostring(G_reader_settings:readSetting("language") or ""):lower():sub(1, 2)
    return Explain.BY_CODE[code] or "English"
end
Explain.BY_CODE = { en = "English", es = "Spanish", fr = "French", de = "German", it = "Italian", pt = "Portuguese", nl = "Dutch", pl = "Polish",
    tr = "Turkish", ru = "Russian", ar = "Arabic", hi = "Hindi", zh = "Chinese", ja = "Japanese", ko = "Korean" }

--- The languages in the order offered: the usual one first.
function Explain.languages()
    local usual = Explain.language()
    local out = { usual }
    for _i, l in ipairs(Explain.LANGUAGES) do if l ~= usual then out[#out + 1] = l end end
    return out
end

--- The menu of languages: on_pick(language). The one picked is the usual
--- one from then on. `other`: { text, callback } for one more row under them
--- (the reader's own translator, from the selection menu).
function Explain.languageMenu(_plugin, on_pick, other)
    local UIManager = require("ui/uimanager")
    local dialog
    local rows, row = {}, {}
    for i, lang in ipairs(Explain.languages()) do
        local label = i == 1 and T(_("Into %1"), lang) or lang
        local one = { text = label, callback = function()
            UIManager:close(dialog)
            G_reader_settings:saveSetting("gzreader_ai_translate_to", lang)
            on_pick(lang)
        end }
        if i == 1 then rows[#rows + 1] = { one }
        else
            row[#row + 1] = one
            if #row == 2 then rows[#rows + 1] = row; row = {} end
        end
    end
    if #row > 0 then rows[#rows + 1] = row end
    if other then
        rows[#rows + 1] = { { text = other.text, callback = function() UIManager:close(dialog); other.callback() end } }
    end
    dialog = require("ui/widget/buttondialog"):new{ title = _("Translate with AI"), title_align = "center", buttons = rows }
    UIManager:show(dialog)
    return dialog
end

--- Start a conversation about the selection with `action` (and `arg`).
function Explain.run(plugin, highlight, index, action, arg)
    local selected = Explain.selection(highlight, index)
    if not selected or not selected:match("%S") then return false end
    local props = type(highlight.ui) == "table" and type(highlight.ui.doc_props) == "table" and highlight.ui.doc_props or {}
    -- (a definition goes with the sentence round the word: what it means there)
    local context = action == "define" and Explain.sentence(highlight, index) or nil
    local chat = Explain.newChat(selected, props.display_title or props.title, props.authors, context)
    Explain.began(chat, highlight, index)
    if action == "define" then
        local ui = highlight.ui
        chat.lookup = function()
            pcall(function() ui:handleEvent(require("ui/event"):new("LookupWord", selected, true)) end)
        end
    end
    pcall(function() highlight:onClose() end) -- (the menu and the selection's marks go; the answer comes over the page)
    return Explain.ask(plugin, chat, action or "explain", arg)
end

--- A conversation begins on `highlight`'s selection (or its highlight
--- `index`), before the menu closes and the selection is let go: where the
--- text is in the book is kept with the conversation, for Save as note.
function Explain.began(chat, highlight, index)
    chat.highlight = highlight
    if index then
        local ok, item = pcall(function() return highlight.ui.annotation.annotations[index] end)
        chat.item = ok and type(item) == "table" and item or nil
    elseif type(highlight.selected_text) == "table" then
        chat.sel = highlight.selected_text
    end
end

--- The selection menu's Translate, with an AI key set up: the languages,
--- and the reader's own translator (Google Translate) under them.
function Explain.translate(plugin, highlight, index)
    local selected = Explain.selection(highlight, index)
    if not selected or not selected:match("%S") then return false end
    Explain.languageMenu(plugin, function(lang) Explain.run(plugin, highlight, index, "translate", lang) end,
        { text = _("Without AI (Google Translate)"), callback = function() highlight:translate(index) end })
    return true
end

--- The sentence `selected` is in, from the words before and after it
--- (`prev`, `next`): what's before is cut after the last full stop, question
--- or exclamation mark (or line break), what's after at the first one. Pure.
function Explain.sentenceFrom(prev, selected, next)
    prev, next = tostring(prev or ""), tostring(next or "")
    local from = 1
    for k = #prev, 1, -1 do
        local c = prev:sub(k, k)
        if c == "\n" or ((c == "." or c == "!" or c == "?") and (k == #prev or prev:sub(k + 1, k + 1):match("[%s\"'\226]"))) then from = k + 1 break end
    end
    -- (a closing quote after the stop belongs to the sentence before)
    local before = prev:sub(from):gsub("^[\"'\226\128\157\153]*%s+", ""):gsub("^%s+", "")
    local stop = next:find("[%.!%?][%s\"'\226]") or next:find("[%.!%?]$") or next:find("\n", 1, true)
    local after = stop and next:sub(1, stop) or next
    after = after:gsub("\n.*$", ""):gsub("%s+$", "")
    local out = (before .. tostring(selected or "") .. after):gsub("%s+", " ")
    return out
end

--- The sentence round the selection (a book that flows: the words either
--- side, from KOReader), or nil. Nothing of the selection is changed.
function Explain.sentence(highlight, index)
    local ok, text = pcall(function()
        local ui = highlight.ui
        local pos0, pos1, sel
        if index then
            local a = ui.annotation.annotations[index]
            pos0, pos1, sel = a.pos0, a.pos1, a.text
        else
            pos0, pos1, sel = highlight.selected_text.pos0, highlight.selected_text.pos1, highlight.selected_text.text
        end
        if not (ui.rolling and type(pos0) == "string" and type(pos1) == "string") then return nil end
        -- (restore_selection: crengine forgets the marked selection when asked for other text)
        local prev, next = ui.document:getSelectedWordContext(sel, Explain.CONTEXT_WORDS, pos0, pos1, true)
        if not prev and not next then return nil end
        return Explain.sentenceFrom(prev, sel, next)
    end)
    return ok and type(text) == "string" and text:match("%S") and text or nil
end

--- Does the selection menu's Dictionary ask the AI service? (A key set up,
--- and Settings → Accounts and services → AI → Dictionary with AI on: it is
--- unless turned off.)
function Explain.dictionaryOn(plugin)
    return Explain.available(plugin) and G_reader_settings:readSetting("gzreader_ai_dictionary") ~= false
end

--- Add the button to this book's selection menu (once per reader).
function Explain.register(plugin, ui)
    local highlight = type(ui) == "table" and ui.highlight
    if type(highlight) ~= "table" or type(highlight.addToHighlightDialog) ~= "function" then return false end
    highlight:addToHighlightDialog(Explain.KEY, function(this, index)
        return {
            text = _("Explain (AI)"),
            show_in_highlight_dialog_func = function() return Explain.available(plugin) end,
            callback = function() Explain.run(plugin, this, index) end,
        }
    end)
    highlight:addToHighlightDialog(Explain.TRANSLATE_KEY, function(this, index)
        return {
            text = _("Translate (AI)"),
            show_in_highlight_dialog_func = function() return Explain.available(plugin) end,
            callback = function() Explain.translate(plugin, this, index) end,
        }
    end)
    highlight:addToHighlightDialog(Explain.DICTIONARY_KEY, function(this, index)
        return {
            text = _("Dictionary (AI)"),
            show_in_highlight_dialog_func = function() return Explain.dictionaryOn(plugin) end,
            callback = function() Explain.run(plugin, this, index, "define") end,
        }
    end)
    return true
end

return Explain
