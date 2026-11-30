--[[--
Editing a flashcard deck in line, as the Memos fork's editor does (its PR #60,
web/src/components/Flashcards/editor): the deck's heading (its name, its part,
its tags) and every card shown as a card to edit where it is.

- A card: Flashcard | Multiple choice, its question, then its answer, or its
  answers each ticked right or not (+ Add answer, × to remove one; the last right
  one stays right), its note (+ Add note; the note's kind tapped to change it),
  the bin to delete it, and + Add flashcard / + Add question after it.
- Tapping a field types into it there (KOReader's InputText in its place, the
  keyboard under it); Enter in a one-line field goes on to the next field.
- Update writes the note back: cards not touched stay as they were, line for line;
  the others are written as GZreader and the fork write a card (Deck.cardMarkdown).
  Cancel leaves the note as it was. Text opens the note editor (the Markdown).

The model (load, the changes, write) is pure (tests/flashdeck_test.lua); the screen
is driven in the emulator (emulator/deck_editor.lua).
]]

local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local DeckEdit = {}

local function Deck() return require("gzreader_flashdeck") end
local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

---------------------------------------------------------------- the model (pure)

--- The line with the deck's tags (the first with #flashcards), its number, or nil.
local function tagsLine(lines)
    for k, l in ipairs(lines) do
        if (" " .. l):lower():find("[%s%(]#flashcards") and not l:match("^%s*%*%*Flashcards:") then return k, l end
    end
    return nil
end

--- A deck's note to edit: { content, entries = { { orig, ec, dirty } }, title, subtitle,
--- tags (its tags' line), had_header }. Pure.
function DeckEdit.load(content)
    content = tostring(content or "")
    local D = Deck()
    local doc = { content = content, entries = {} }
    for i = 1, #D.split(content).cards do
        local ec = D.editable(content, i)
        if ec then doc.entries[#doc.entries + 1] = { orig = i, ec = ec } end
    end
    local h = D.header(content)
    doc.had_header = h ~= nil
    doc.title, doc.subtitle = h and h.title or "", h and h.subtitle or ""
    local _, tags = tagsLine(D._lines(content))
    doc.tags = tags and trim(tags) or "#flashcards"
    return doc
end

--- How many cards the deck has now. Pure.
function DeckEdit.count(doc) return #doc.entries end

--- A new empty card (`question`: a multiple-choice question) after entry `pos` (0: first;
--- nil: after the last). Returns its place. Pure.
function DeckEdit.add(doc, pos, question)
    pos = pos or #doc.entries
    local e = { ec = Deck().emptyCard(question), dirty = true, new = true }
    table.insert(doc.entries, pos + 1, e)
    doc.changed = true
    return pos + 1
end

--- Entry `pos` deleted. Pure.
function DeckEdit.remove(doc, pos)
    if doc.entries[pos] then table.remove(doc.entries, pos); doc.changed = true end
end

--- Something in entry `e` changed.
function DeckEdit.touch(doc, e) e.dirty = true; doc.changed = true end

--- A flashcard made a multiple-choice question (`mc`) or back, as the fork: its answer the
--- first right answer and one empty wrong answer; back, the right answers joined. Pure.
function DeckEdit.setType(doc, e, mc)
    local ec = e.ec
    if mc == (ec.options ~= nil) then return end
    if mc then
        ec.options = { { text = (tostring(ec.answer or ""):match("^[^\n]*") or ""), right = true }, { text = "", right = false } }
        ec.answer = ""
    else
        local rights = {}
        for _i, o in ipairs(ec.options) do if o.right and trim(o.text) ~= "" then rights[#rights + 1] = trim(o.text) end end
        ec.answer, ec.options = table.concat(rights, ", "), nil
    end
    DeckEdit.touch(doc, e)
end

--- Answer `i` ticked right or not; the last right one stays right. Pure.
function DeckEdit.toggleRight(doc, e, i)
    local o = e.ec.options and e.ec.options[i]
    if not o then return end
    if o.right then
        local n = 0
        for _j, x in ipairs(e.ec.options) do if x.right then n = n + 1 end end
        if n <= 1 then return false end
    end
    o.right = not o.right
    DeckEdit.touch(doc, e)
    return true
end

--- A wrong answer added (its place returned), or answer `i` removed (two stay; a right one
--- removed hands its tick on). Pure.
function DeckEdit.addOption(doc, e)
    e.ec.options[#e.ec.options + 1] = { text = "", right = false }
    DeckEdit.touch(doc, e)
    return #e.ec.options
end
function DeckEdit.removeOption(doc, e, i)
    local opts = e.ec.options
    if not opts or #opts <= 2 or not opts[i] then return false end
    local was = table.remove(opts, i)
    local any = false
    for _j, x in ipairs(opts) do if x.right then any = true end end
    if was.right and not any then opts[1].right = true end
    DeckEdit.touch(doc, e)
    return true
end

DeckEdit.KINDS = { "note", "tip", "important", "warning", "caution" }

--- The note's next kind (Note, Tip, Important, Warning, Caution, round again). Pure.
function DeckEdit.nextKind(doc, e)
    local k = 1
    for i, x in ipairs(DeckEdit.KINDS) do if x == (e.ec.kind or "note") then k = i end end
    e.ec.kind = DeckEdit.KINDS[k % #DeckEdit.KINDS + 1]
    DeckEdit.touch(doc, e)
end

--- Field `key` of entry `e` (or the deck's: e nil) set to `text` ("question", "answer",
--- "note", "opt" with `i`; the deck's "title", "subtitle", "tags"). Pure.
function DeckEdit.set(doc, e, key, text, i)
    text = tostring(text or "")
    if not e then
        if doc[key] ~= text then doc[key] = text; doc.changed = true; doc[key .. "_changed"] = true end
        return
    end
    local ec = e.ec
    if key == "opt" then
        if ec.options and ec.options[i] and ec.options[i].text ~= text then ec.options[i].text = text; DeckEdit.touch(doc, e) end
    elseif ec[key] ~= text then
        ec[key] = text
        DeckEdit.touch(doc, e)
    end
end

--- Field `key`'s text now.
function DeckEdit.get(doc, e, key, i)
    if not e then return doc[key] or "" end
    if key == "opt" then return (e.ec.options and e.ec.options[i] or {}).text or "" end
    return e.ec[key] or ""
end

--- The cards that can't be saved as they are: { { pos, why } } (an empty new card is left
--- out instead: Update drops it). Pure.
function DeckEdit.problems(doc)
    local out = {}
    for pos, e in ipairs(doc.entries) do
        if e.dirty and not DeckEdit.blank(e.ec) then
            local ok, why = Deck().cardReady(e.ec)
            if not ok then out[#out + 1] = { pos = pos, why = why } end
        end
    end
    return out
end

--- Is the card still empty (nothing typed)? Pure.
function DeckEdit.blank(ec)
    if trim(ec.question) ~= "" or trim(ec.answer) ~= "" or trim(ec.note) ~= "" then return false end
    for _i, o in ipairs(ec.options or {}) do if trim(o.text) ~= "" then return false end end
    return true
end

--- The note's text with the changes: cards not touched kept line for line, the others
--- written as Deck.cardMarkdown, new ones after the card they were added after (or where
--- the cards start), empty new ones left out; the heading and the tags' line. Pure.
function DeckEdit.write(doc)
    local D = Deck()
    local content = doc.content
    local lines = D._lines(content)
    local cards = D.split(content).cards
    -- each entry goes after the original card before it (0: before the first)
    local groups, anchor = {}, 0
    for _i, e in ipairs(doc.entries) do
        if e.orig then anchor = e.orig end
        if not (e.new and DeckEdit.blank(e.ec)) then
            groups[anchor] = groups[anchor] or {}
            table.insert(groups[anchor], e)
        end
    end
    local out = {}
    local function push(l) out[#out + 1] = l end
    local function emit(list)
        for n, e in ipairs(list) do
            if n > 1 then push("") end
            if e.orig and not e.dirty then
                local c = cards[e.orig]
                for k = c.from, c.to do push(lines[k]) end
            else
                for l in (D.cardMarkdown(e.ec) .. "\n"):gmatch("([^\n]*)\n") do push(l) end
            end
        end
    end
    if #cards == 0 then
        for _i, l in ipairs(lines) do push(l) end
        if groups[0] then
            while #out > 0 and not out[#out]:match("%S") do out[#out] = nil end
            if #out > 0 then push("") end
            emit(groups[0])
        end
    else
        for k = 1, cards[1].from - 1 do push(lines[k]) end
        if groups[0] then
            emit(groups[0])
            push("")
        end
        for k, c in ipairs(cards) do
            local list = groups[k] or {}
            emit(list)
            local stop = cards[k + 1] and cards[k + 1].from - 1 or #lines
            local from = c.to + 1
            -- (nothing left of this card: the blank line after it goes too)
            if #list == 0 and lines[from] and not lines[from]:match("%S") then from = from + 1 end
            for j = from, stop do push(lines[j]) end
        end
    end
    local text = table.concat(out, "\n")
    -- the tags' line and the heading
    if doc.tags_changed then
        local L = D._lines(text)
        local k = tagsLine(L)
        local tags = trim(doc.tags)
        if k then L[k] = tags ~= "" and tags or "#flashcards" else table.insert(L, 1, tags) end
        text = table.concat(L, "\n")
    end
    if doc.title_changed or doc.subtitle_changed then
        text = D.setHeader(text, doc.title, doc.subtitle)
    end
    return text
end

---------------------------------------------------------------- the screen

local W
local function widgets()
    if W then return W end
    W = {
        Blitbuffer = require("ffi/blitbuffer"),
        Font = require("ui/font"),
        FrameContainer = require("ui/widget/container/framecontainer"),
        Geom = require("ui/geometry"),
        GestureRange = require("ui/gesturerange"),
        HorizontalGroup = require("ui/widget/horizontalgroup"),
        HorizontalSpan = require("ui/widget/horizontalspan"),
        InputContainer = require("ui/widget/container/inputcontainer"),
        LineWidget = require("ui/widget/linewidget"),
        Size = require("ui/size"),
        TextBoxWidget = require("ui/widget/textboxwidget"),
        TextWidget = require("ui/widget/textwidget"),
        UIManager = require("ui/uimanager"),
        VerticalGroup = require("ui/widget/verticalgroup"),
        VerticalSpan = require("ui/widget/verticalspan"),
        WidgetContainer = require("ui/widget/container/widgetcontainer"),
        Device = require("device"),
        Touch = require("gzreader_touch"),
    }
    W.Screen = W.Device.screen
    W.S = function(px) return W.Screen:scaleBySize(px) end
    return W
end

-- the fields' words, as the fork's placeholders
DeckEdit.PLACEHOLDER = {
    question = _("Question"), answer = _("Answer"), note = _("Why it's right (optional)"),
    title = _("Deck's name"), subtitle = _("Part or topic"), tags = "#flashcards",
    right = _("Right answer"), wrong = _("Wrong answer"),
}
-- one line (Enter goes on to the next field) or several
DeckEdit.MULTILINE = { answer = true, note = true }

local Screen

local function screenClass()
    if Screen then return Screen end
    widgets()
    local S = W.S

    -- Something to tap (or reach with the keys): it keeps where it was drawn.
    local Zone = W.InputContainer:extend{ fn = nil, screen = nil, focusable = true }
    function Zone:init()
        local size = self[1]:getSize()
        self.dimen = W.Geom:new{ x = 0, y = 0, w = size.w, h = size.h }
        if W.Touch.on() then
            self.ges_events = { TapZone = { W.GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
    end
    function Zone:onTapZone()
        if self.screen.closed then return true end
        self.screen:run(self.fn)
        return true
    end
    function Zone:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self[1]:paintTo(bb, x, y)
        if self.screen.focus_zone == self then
            bb:paintBorder(x - S(3), y - S(3), self.dimen.w + S(6), self.dimen.h + S(6), S(2), W.Blitbuffer.COLOR_BLACK, S(4))
        end
    end

    -- The page's cards, drawn `shift` up (a field kept above the keyboard).
    local Body = W.WidgetContainer:extend{ shift = 0 }
    function Body:getSize() return self.dimen end
    function Body:paintTo(bb, x, y)
        self[1]:paintTo(bb, x, y - self.shift)
    end

    Screen = W.InputContainer:extend{ name = "deck editor", gz_deck_editor = true }

    function Screen:init()
        local sw, sh = W.Screen:getWidth(), W.Screen:getHeight()
        self.dimen = W.Geom:new{ x = 0, y = 0, w = sw, h = sh }
        self.first = self.first or 0
        self.touch = W.Touch.on()
        -- (taps reach the page under the on-screen keyboard, as in the note editor)
        if self.touch then self.is_always_active = true end
        self.key_events = {
            FocusUp = { { "Up" } }, FocusDown = { { "Down" } },
            PagePrev = { { "Left" } }, PageNext = { { "Right" } },
            FocusPress = { { "Press" } },
            DeckMenu = { { "Menu" } },
            CloseDeckEditor = { { W.Device.input and W.Device.input.group and W.Device.input.group.Back or "Back" } },
        }
        if self.touch then
            self.ges_events = { Swipe = { W.GestureRange:new{ ges = "swipe", range = function() return self.dimen end } } }
        end
        self:build()
    end

    function Screen:fonts()
        return {
            q = W.Font:getFace("NotoSans-Bold.ttf", 19), text = W.Font:getFace("cfont", 18),
            small = W.Font:getFace("cfont", 15), cap = W.Font:getFace("smallinfofont", 14),
            title = W.Font:getFace("NotoSans-Bold.ttf", 21),
        }
    end

    --- A zone of this page (in the order the keys go through them).
    function Screen:zone(widget, fn, o)
        local z = Zone:new{ widget, fn = fn, screen = self }
        if o and o.key then z.key_id = o.key end
        self.zones[#self.zones + 1] = z
        return z
    end

    --- A button with words (`primary`: dark, white words; `selected`: the segment chosen).
    function Screen:pill(text, fn, o)
        o = o or {}
        local F = self:fonts()
        local dark = o.selected
        local tw = W.TextWidget:new{ text = text, face = o.face or F.small, bold = o.bold or dark,
            fgcolor = dark and W.Blitbuffer.COLOR_WHITE or (o.grey and W.Blitbuffer.COLOR_DARK_GRAY or W.Blitbuffer.COLOR_BLACK) }
        local f = W.FrameContainer:new{ tw, padding = 0, padding_left = S(10), padding_right = S(10), padding_top = S(5), padding_bottom = S(5),
            bordersize = o.border == false and 0 or W.Size.border.thin, radius = S(6),
            background = dark and W.Blitbuffer.COLOR_BLACK or nil }
        return self:zone(f, fn, o)
    end

    --- A field: its words (or its placeholder in grey), tapped to type there; the one being
    --- typed into is KOReader's InputText in its place.
    function Screen:field(e, key, width, o)
        o = o or {}
        local F = self:fonts()
        local face = o.face or F.text
        local a = self.active
        local pos = e and e.pos or 0
        local id = key .. ":" .. tostring(o.i or "")
        if a and a.pos == pos and a.key == key and a.i == o.i then
            local InputText = require("ui/widget/inputtext")
            local multi = DeckEdit.MULTILINE[key]
            local line_h = face.size and math.floor(face.size * 1.6) or S(28)
            local input = InputText:new{
                text = DeckEdit.get(self.doc, e and e.entry, key, o.i), hint = o.hint or DeckEdit.PLACEHOLDER[key],
                width = width, height = multi and line_h * 4 or nil, scroll = multi or false,
                face = face, parent = self, focused = true, padding = S(4), margin = 0, bordersize = W.Size.border.thin,
                gz_multiline = multi or nil,
                enter_callback = (not multi) and function() self:commit(true) end or nil,
            }
            self.input = input
            -- (where it's drawn kept, to keep it above the keyboard)
            local rec = W.WidgetContainer:new{ dimen = W.Geom:new{ w = input:getSize().w, h = input:getSize().h }, input }
            function rec:paintTo(bb, x, y) self.dimen.x, self.dimen.y = x, y; input:paintTo(bb, x, y) end
            self.active_widget = rec
            return rec
        end
        local text = DeckEdit.get(self.doc, e and e.entry, key, o.i)
        local empty = trim(text) == ""
        local tb = W.TextBoxWidget:new{ text = empty and (o.hint or DeckEdit.PLACEHOLDER[key]) or text, face = face, width = width,
            bgcolor = o.bg,
            bold = o.bold and not empty, fgcolor = empty and W.Blitbuffer.COLOR_DARK_GRAY or W.Blitbuffer.COLOR_BLACK,
            height = o.max_h, height_overflow_show_ellipsis = o.max_h and true or nil }
        local f = W.FrameContainer:new{ tb, padding = S(4), margin = 0, bordersize = 0, background = o.bg }
        return self:zone(f, function() self:activate({ pos = pos, key = key, i = o.i }) end, { key = id })
    end

    local function rule(w) return W.LineWidget:new{ dimen = W.Geom:new{ w = w, h = W.Size.line.thin }, background = W.Blitbuffer.COLOR_LIGHT_GRAY } end
    local function gap(h) return W.VerticalSpan:new{ width = h } end

    --- A box round a card (as the fork's card editors on the note).
    local function box(inner, w)
        return W.FrameContainer:new{ inner, width = w, padding = S(12), margin = 0, bordersize = W.Size.border.thin, radius = S(10) }
    end

    --- The deck's heading: its name, part and tags, how many cards, and adding one.
    function Screen:headerBlock(w)
        local F = self:fonts()
        local inner = w - 2 * S(12) - 2 * W.Size.border.thin
        local n = DeckEdit.count(self.doc)
        local g = W.VerticalGroup:new{ align = "left",
            W.TextWidget:new{ text = T(_("Deck \u{00B7} %1"), n == 1 and _("1 card") or T(_("%1 cards"), n)), face = F.cap, fgcolor = W.Blitbuffer.COLOR_DARK_GRAY },
            gap(S(4)),
            self:field(nil, "title", inner, { face = F.title, bold = true }),
            self:field(nil, "subtitle", inner),
            self:field(nil, "tags", inner, { face = F.small }),
            gap(S(8)), rule(inner), gap(S(8)),
            W.HorizontalGroup:new{
                self:pill("+ " .. _("Add flashcard"), function() self:addCard(nil, false) end, { border = false, key = "add-card" }),
                W.HorizontalSpan:new{ width = S(12) },
                self:pill("+ " .. _("Add question"), function() self:addCard(nil, true) end, { border = false, key = "add-question" }),
            },
        }
        return box(g, w)
    end

    --- Card `pos` as its editor.
    function Screen:cardBlock(pos, w)
        local F = self:fonts()
        local e = self.doc.entries[pos]
        local ec = e.ec
        local ref = { pos = pos, entry = e }
        local inner = w - 2 * S(12) - 2 * W.Size.border.thin
        local mc = ec.options ~= nil
        local seg = W.HorizontalGroup:new{
            self:pill(_("Flashcard"), function() DeckEdit.setType(self.doc, e, false); self:redraw() end, { selected = not mc, key = "type" }),
            self:pill(_("Multiple choice"), function() DeckEdit.setType(self.doc, e, true); self:redraw() end, { selected = mc, key = "type-mc" }),
        }
        local del = self:pill(_("Delete"), function() self:removeCard(pos) end, { grey = true, key = "delete" })
        local top = W.HorizontalGroup:new{ align = "center", seg,
            W.HorizontalSpan:new{ width = math.max(S(8), inner - seg:getSize().w - del:getSize().w) }, del }
        local g = W.VerticalGroup:new{ align = "left", top, gap(S(8)),
            self:field(ref, "question", inner, { face = F.q, bold = true }), gap(S(6)), rule(inner), gap(S(6)) }
        if mc then
            g[#g + 1] = W.TextWidget:new{ text = _("Tick the right answers"), face = F.cap, fgcolor = W.Blitbuffer.COLOR_DARK_GRAY }
            g[#g + 1] = gap(S(4))
            for i, o in ipairs(ec.options) do
                local tick = self:pill(o.right and "\u{2611}" or "\u{2610}", function()
                    DeckEdit.toggleRight(self.doc, e, i); self:redraw()
                end, { border = false, face = F.q, key = "tick:" .. i })
                local x = #ec.options > 2 and self:pill("\u{00D7}", function()
                    DeckEdit.removeOption(self.doc, e, i); self:redraw()
                end, { border = false, face = F.q, grey = true, key = "remove:" .. i }) or W.HorizontalSpan:new{ width = S(36) }
                local fw = inner - tick:getSize().w - x:getSize().w - S(8)
                g[#g + 1] = W.HorizontalGroup:new{ align = "center", tick, W.HorizontalSpan:new{ width = S(4) },
                    self:field(ref, "opt", fw, { i = i, hint = o.right and DeckEdit.PLACEHOLDER.right or DeckEdit.PLACEHOLDER.wrong }),
                    W.HorizontalSpan:new{ width = S(4) }, x }
            end
            g[#g + 1] = self:pill("+ " .. _("Add answer"), function()
                local i = DeckEdit.addOption(self.doc, e)
                self:activate({ pos = pos, key = "opt", i = i })
            end, { border = false, key = "add-answer" })
        else
            g[#g + 1] = self:field(ref, "answer", inner)
        end
        g[#g + 1] = gap(S(8))
        if trim(ec.note) ~= "" or e.note_open or (self.active and self.active.pos == pos and self.active.key == "note") then
            local name = require("gzreader_flashdeck").NOTE_NAMES[ec.kind or "note"] or _("Note")
            local tint = W.Blitbuffer.Color8(0xEE)
            local panel = W.VerticalGroup:new{ align = "left",
                self:pill("\u{24D8} " .. name, function() DeckEdit.nextKind(self.doc, e); self:redraw() end, { border = false, bold = true, key = "kind" }),
                self:field(ref, "note", inner - 2 * S(8), { bg = tint }),
            }
            g[#g + 1] = W.FrameContainer:new{ panel, padding = S(6), margin = 0, bordersize = 0, radius = S(8), background = tint }
        else
            g[#g + 1] = self:pill("+ " .. _("Add note"), function()
                e.note_open = true
                self:activate({ pos = pos, key = "note" })
            end, { border = false, key = "add-note" })
        end
        g[#g + 1] = gap(S(8))
        g[#g + 1] = rule(inner)
        g[#g + 1] = gap(S(6))
        g[#g + 1] = W.HorizontalGroup:new{
            self:pill("+ " .. _("Add flashcard"), function() self:addCard(pos, false) end, { border = false, key = "add-card" }),
            W.HorizontalSpan:new{ width = S(12) },
            self:pill("+ " .. _("Add question"), function() self:addCard(pos, true) end, { border = false, key = "add-question" }),
        }
        return box(g, w)
    end

    function Screen:block(pos, w)
        if pos == 0 then return self:headerBlock(w) end
        return self:cardBlock(pos, w)
    end

    --- The keyboard's height (0 when nothing's being typed).
    function Screen:keyboardH()
        if not self.input or not (self.touch or W.Touch.dpad()) then return 0 end
        local kb = self.input.keyboard
        return kb and kb.dimen and kb.dimen.h or math.floor(self.dimen.h * 0.4)
    end

    function Screen:build()
        local NoteBar = require("gzreader_notebar")
        local sw, sh = self.dimen.w, self.dimen.h
        local n = DeckEdit.count(self.doc)
        self.zones = {}
        self.input, self.active_widget = nil, nil
        local bar
        local hint = n == 1 and _("1 card") or T(_("%1 cards"), n)
        if self.touch then
            bar = NoteBar.build{ width = sw, title = _("Edit deck"), hint = hint,
                back = function() self:run(function() self:onCancel() end) end, back_icon = "close",
                icons = { { "text", "text", function() self:run(function() self:onText() end) end } },
                action = { "update", _("Update"), function() self:run(function() self:onUpdate() end) end },
                tap = function(wd, fn) local z = Zone:new{ wd, fn = fn, screen = self, focusable = false }; return z end }
        else
            bar = NoteBar.build{ width = sw, title = _("Edit deck"), hint = hint,
                note = self.active and _("Press: next field \u{00B7} Back: done")
                    or (W.Touch.keys() and _("U update \u{00B7} T text \u{00B7} Back cancel") or _("Menu: update or text")) }
        end
        local bar_h = bar:getSize().h
        local margin = S(14)
        local w = sw - 2 * margin
        -- (a field being typed into: the page starts at its card, kept above the keyboard)
        local body_h = sh - bar_h
        local footer_h = S(40)
        local list = W.VerticalGroup:new{ align = "left", W.VerticalSpan:new{ width = S(10) } }
        local used, last = S(10), nil
        local space = body_h - footer_h
        for pos = self.first, n do
            local before = #self.zones
            local b = self:block(pos, w)
            local h = b:getSize().h + S(12)
            if used + h > space and last ~= nil then
                -- (doesn't fit: its zones go)
                for k = #self.zones, before + 1, -1 do self.zones[k] = nil end
                if self.input and (self.active.pos or 0) == pos then self.input = nil end
                b:free()
                break
            end
            list[#list + 1] = W.HorizontalGroup:new{ W.HorizontalSpan:new{ width = margin }, b }
            list[#list + 1] = W.VerticalSpan:new{ width = S(12) }
            used = used + h
            last = pos
        end
        self.last_shown = last or self.first
        local kb_h = self:keyboardH()
        local body = Body:new{ dimen = W.Geom:new{ w = sw, h = body_h }, list, shift = 0 }
        self.body = body
        -- the pages: ‹ cards a–b of n ›
        local from, to = math.max(1, self.first), self.last_shown
        local where = n == 0 and _("No cards yet") or (to < 1 and T(_("%1 cards"), n) or (from == to and T(_("Card %1 of %2"), from, n)) or T(_("Cards %1\u{2013}%2 of %3"), from, to, n))
        local F = self:fonts()
        local footer = W.HorizontalGroup:new{ align = "center",
            self:pill("\u{2039}", function() self:onPagePrev() end, { border = false, face = F.title, key = "prev", grey = self.first == 0 }),
            W.HorizontalSpan:new{ width = S(20) },
            W.TextWidget:new{ text = where, face = F.small },
            W.HorizontalSpan:new{ width = S(20) },
            self:pill("\u{203A}", function() self:onPageNext() end, { border = false, face = F.title, key = "next", grey = self.last_shown >= n }),
        }
        self.footer = footer
        self.bar = bar
        self.bar_h, self.body_h, self.footer_h, self.kb_h = bar_h, body_h, footer_h, kb_h
        -- the keys: the zones in the order they're drawn
        self.focusables = {}
        for _i, z in ipairs(self.zones) do if z.focusable ~= false then self.focusables[#self.focusables + 1] = z end end
        if not self.touch and not self.input and #self.focusables > 0 then
            self.focus_i = math.max(1, math.min(self.focus_i or 1, #self.focusables))
            self.focus_zone = self.focusables[self.focus_i]
        else
            self.focus_zone = nil
        end
        self[1] = nil
    end

    function Screen:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        bb:paintRect(x, y, self.dimen.w, self.dimen.h, W.Blitbuffer.COLOR_WHITE)
        self.body:paintTo(bb, x, y + self.bar_h)
        -- the field being typed into kept above the keyboard
        if self.active_widget and self.kb_h > 0 then
            local d = self.active_widget.dimen
            local limit = self.dimen.h - self.kb_h - S(8)
            if d and d.y + d.h > limit and self.body.shift == 0 then
                self.body.shift = d.y + d.h - limit
                bb:paintRect(x, y, self.dimen.w, self.dimen.h, W.Blitbuffer.COLOR_WHITE)
                self.body:paintTo(bb, x, y + self.bar_h)
            end
        end
        if not self.input then
            local fs = self.footer:getSize()
            local fy = y + self.dimen.h - self.footer_h
            bb:paintRect(x, fy, self.dimen.w, self.footer_h, W.Blitbuffer.COLOR_WHITE)
            self.footer:paintTo(bb, x + math.floor((self.dimen.w - fs.w) / 2), fy + math.floor((self.footer_h - fs.h) / 2))
        end
        bb:paintRect(x, y, self.dimen.w, self.bar_h, W.Blitbuffer.COLOR_WHITE)
        self.bar:paintTo(bb, x, y)
    end

    function Screen:handleEvent(ev)
        -- (the bar, the page's zones and the field being typed into get the event first)
        if ev.handler == "onGesture" then
            for _i, w in ipairs({ self.bar, self.input }) do
                if w and w:handleEvent(ev) then return true end
            end
            for k = #self.zones, 1, -1 do if self.zones[k]:handleEvent(ev) then return true end end
        elseif self.input and ev.handler ~= "onCloseWidget" and ev.handler ~= "onShow" then
            if self.input:handleEvent(ev) then return true end
        end
        return W.InputContainer.handleEvent(self, ev)
    end

    function Screen:redraw(full)
        if self.closed then return end
        self:build()
        W.UIManager:setDirty(self, full and "full" or "ui")
        -- (the on-screen keyboard on touch Kindles and the Kindle 4; keyboard Kindles type on their keys)
        if self.input and (self.touch or W.Touch.dpad()) then
            local input = self.input
            W.UIManager:nextTick(function() if self.input == input then input:onShowKeyboard() end end)
        end
    end

    --- Run `fn` with what's being typed kept first.
    function Screen:run(fn)
        if self.input then self:commit(false, true) end
        fn()
    end

    --- Type into field `a` ({ pos, key, i }): its card first on the page.
    function Screen:activate(a)
        if self.input then self:commit(false, true) end
        self.active = a
        self.first = a.pos
        self:redraw()
    end

    --- Keep what's typed; `next`: on to the next field (Enter); `quiet`: no redraw.
    function Screen:commit(next, quiet)
        local a, input = self.active, self.input
        if not (a and input) then self.active = nil; return end
        local e = a.pos > 0 and self.doc.entries[a.pos] or nil
        DeckEdit.set(self.doc, e, a.key, input:getText(), a.i)
        pcall(function() input:onCloseKeyboard() end)
        self.input, self.active = nil, nil
        if next then
            local after = DeckEdit.nextField(self.doc, a)
            if after then return self:activate(after) end
        end
        if not quiet then self:redraw() end
    end

    function Screen:addCard(after, question)
        local pos = DeckEdit.add(self.doc, after, question)
        self:activate({ pos = pos, key = "question" })
    end

    function Screen:removeCard(pos)
        DeckEdit.remove(self.doc, pos)
        if self.first > DeckEdit.count(self.doc) then self.first = math.max(0, DeckEdit.count(self.doc)) end
        self:redraw()
    end

    function Screen:close()
        self.closed = true
        if self.input then pcall(function() self.input:onCloseKeyboard() end) end
        W.UIManager:close(self)
    end

    function Screen:onUpdate()
        local bad = DeckEdit.problems(self.doc)
        if #bad > 0 then
            self.first = bad[1].pos
            self:redraw()
            W.UIManager:show(require("ui/widget/infomessage"):new{ timeout = 3,
                text = T(_("Card %1: %2"), bad[1].pos, bad[1].why) })
            return true
        end
        local content = DeckEdit.write(self.doc)
        self:close()
        Log.info("flashcards: a deck edited in line,", DeckEdit.count(self.doc), "cards")
        if content ~= self.doc.content and self.on_save then self.on_save(content) end
        return true
    end

    function Screen:onCancel()
        if not self.doc.changed then self:close(); return true end
        W.UIManager:show(require("ui/widget/confirmbox"):new{ text = _("Leave without saving your changes to the deck?"),
            ok_text = _("Leave"), cancel_text = _("Keep editing"), ok_callback = function() self:close() end })
        return true
    end

    --- The Markdown in the note editor (the changes kept first).
    function Screen:onText()
        local content = DeckEdit.write(self.doc)
        self:close()
        if self.on_text then self.on_text(content ~= self.doc.content and content or nil) end
        return true
    end

    function Screen:onCloseDeckEditor()
        if self.input then self:commit(); return true end
        return self:onCancel()
    end

    function Screen:onPageNext()
        if self.last_shown >= DeckEdit.count(self.doc) then return true end
        self.first = self.last_shown + 1
        self.focus_i = 1
        self:redraw()
        return true
    end

    function Screen:onPagePrev()
        if self.first == 0 then return true end
        -- back as far as a page holds
        local sw = self.dimen.w
        local w = sw - 2 * S(14)
        local space = self.body_h - self.footer_h
        local used, first = 0, self.first
        local keep = self.zones
        self.zones = {}
        for pos = self.first - 1, 0, -1 do
            local b = self:block(pos, w)
            local h = b:getSize().h + S(12)
            b:free()
            if used + h > space and first ~= self.first then break end
            used, first = used + h, pos
        end
        self.zones = keep
        self.first = first
        self.focus_i = 1
        self:redraw()
        return true
    end

    function Screen:onSwipe(_arg, ges)
        if self.input then return false end
        if ges.direction == "north" or ges.direction == "west" then return self:onPageNext() end
        if ges.direction == "south" or ges.direction == "east" then return self:onPagePrev() end
        return false
    end

    --- The keys: ▲▼ through the page's fields and buttons (to the next page past the last),
    --- Press: the one chosen (a field: typed into; Press again keeps it and goes on).
    function Screen:moveFocus(d)
        if self.touch or self.input then return false end
        local i = (self.focus_i or 1) + d
        if i > #self.focusables then return self:onPageNext() end
        if i < 1 then
            if self.first == 0 then return true end
            self:onPagePrev()
            self.focus_i = #self.focusables
            self:redraw()
            return true
        end
        self.focus_i = i
        self.focus_zone = self.focusables[i]
        W.UIManager:setDirty(self, "ui")
        return true
    end
    function Screen:onFocusUp() return self:moveFocus(-1) end
    function Screen:onFocusDown() return self:moveFocus(1) end
    function Screen:onFocusPress()
        if self.input then self:commit(true); return true end
        if self.touch then return false end
        local z = self.focus_zone
        if z then self:run(z.fn) end
        return true
    end

    --- Menu (the Kindle 4, and any with the key): Update, Text, Leave.
    function Screen:onDeckMenu()
        if self.input then self:commit() end
        local dialog
        local function run(fn) return function() W.UIManager:close(dialog); fn() end end
        dialog = require("gzreader_notes").keyedDialog(_("Edit deck"), {
            { { text = _("Update"), align = "left", callback = run(function() self:onUpdate() end) } },
            { { text = _("Edit as text"), align = "left", callback = run(function() self:onText() end) } },
            { { text = _("Leave without saving"), align = "left", callback = run(function() self:onCancel() end) } },
        })
        return true
    end

    --- Keyboard Kindles' letters: U update, T text (when nothing's being typed).
    function Screen:onKeyPress(key)
        if self.input or self.touch then return false end
        if key.key == "U" then return self:onUpdate() end
        if key.key == "T" then return self:onText() end
        return false
    end

    return Screen
end

--- The field after `a` ({ pos, key, i }) on its card: question → answer (or the first
--- answer) → the next answer…; nil after the last. The deck's: title → part → tags. Pure.
function DeckEdit.nextField(doc, a)
    if a.pos == 0 then
        local order = { title = "subtitle", subtitle = "tags" }
        return order[a.key] and { pos = 0, key = order[a.key] } or nil
    end
    local e = doc.entries[a.pos]
    if not e then return nil end
    local opts = e.ec.options
    if a.key == "question" then
        if opts then return { pos = a.pos, key = "opt", i = 1 } end
        return { pos = a.pos, key = "answer" }
    end
    if a.key == "opt" and opts and a.i < #opts then return { pos = a.pos, key = "opt", i = a.i + 1 } end
    return nil
end

--- Edit note `memo`'s deck in line. o: first (the card to start at; 0 the heading),
--- on_save(content), on_text(content or nil: unchanged). Returns the screen.
function DeckEdit.show(memo, o)
    o = o or {}
    local doc = DeckEdit.load(memo.content)
    local v = screenClass():new{ doc = doc, memo = memo, first = math.max(0, math.min(o.first or 0, DeckEdit.count(doc))),
        on_save = o.on_save, on_text = o.on_text }
    widgets().UIManager:show(v, "full")
    return v
end

DeckEdit._screenClass = screenClass

return DeckEdit
