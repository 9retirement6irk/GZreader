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
- **Quiz me**: every card, in a random order. A card you miss comes round
  once more, and the end says how many you got right the first time.
  - **Multiple choice** when the Memos fork's text generation is set up
    (Settings → AI there): the fork's AI writes three wrong answers for each
    card (POST /api/flashcards/choices, `Memos:flashcardChoices`), shown with
    the right one in a random order. Kept on the Kindle for that deck as it
    is, so the next quiz on it needs neither Wi-Fi nor the fork's AI again.
  - Otherwise (stock Memos, Wi-Fi off, no text generation, a card too long
    to choose from): **Show answer**, then **Again** or **Got it**.
  - What's sent: only the note's name; the fork reads its cards itself, and
    only from a note you can read. Nothing is saved to Memos.
  - Like the fork's, this quiz doesn't move the cards in the review boxes
    of the book quiz (gzreader_flashcards.lua's Quiz me in a book).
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
            if q ~= "" and a ~= "" then cards[#cards + 1] = { q = q, a = a } else keep(i, stop) end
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
                if trim(q) ~= "" and a ~= "" then cards[#cards + 1] = { q = trim(q), a = a } else keep(i, j - 1) end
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
        out[i] = { q = c.q, a = c.a, wrong = wrong }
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
        choices = false, picked = nil, revealed = false }
end

function Quiz.turn(s) return s.queue[s.at] end
function Quiz.finished(s) return s.at > #s.queue end

--- Does any card in the quiz have answers to choose from?
function Quiz.multipleChoice(s)
    for _i, t in ipairs(s.queue) do if #t.options > 0 then return true end end
    return false
end

--- The card answered (knew it or not): counted when it was its first time, and asked
--- once more at the end when missed then.
function Quiz.mark(s, knew)
    local t = Quiz.turn(s)
    if not t or s.marked then return end
    s.marked = true
    local first = not s.asked[t.id]
    if first and knew then s.right = s.right + 1 end
    s.asked[t.id] = true
    if first and not knew then s.queue[#s.queue + 1] = t end
end

--- Answer `i` of a multiple-choice card picked: true when it's the right one.
function Quiz.pick(s, i)
    local t = Quiz.turn(s)
    if not t or s.picked or not t.options[i] then return nil end
    s.picked = i
    local right = t.options[i] == t.card.a
    Quiz.mark(s, right)
    return right
end

function Quiz.reveal(s) s.revealed = true end

--- On to the next card.
function Quiz.next(s)
    s.at, s.picked, s.revealed, s.marked = s.at + 1, nil, false, nil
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

--- A card, as an index card: a box (`w` x `h`, its frame's colour `hex` on colour screens),
--- the cards under it drawn as a stack when `stack`.
local function cardWidget(W, w, h, inside, o)
    o = o or {}
    local Card = W.WidgetContainer:extend{}
    function Card:getSize() return W.Geom:new{ w = w, h = h } end
    function Card:paintTo(bb, x, y)
        self.dimen = W.Geom:new{ x = x, y = y, w = w, h = h }
        local off, r = W.S(7), W.S(10)
        local cw, ch = w - (o.stack and off or 0), h - (o.stack and off or 0)
        if o.stack then
            -- (the card under it, a little lower and to the right)
            bb:paintRoundedRect(x + off, y + off, cw, ch, W.Blitbuffer.COLOR_WHITE, r)
            W.GC.border(bb, x + off, y + off, cw, ch, W.Size.border.thin, nil, W.Blitbuffer.COLOR_DARK_GRAY, r)
        end
        bb:paintRoundedRect(x, y, cw, ch, W.Blitbuffer.COLOR_WHITE, r)
        -- (an index card's red line under its top, on colour screens)
        if o.ruled and W.GC.on() then W.GC.rect(bb, x + W.S(14), y + W.S(44), cw - W.S(28), W.S(2), "#e03131", nil) end
        self[1]:paintTo(bb, x + math.floor((cw - self[1]:getSize().w) / 2), y + math.floor((ch - self[1]:getSize().h) / 2))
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

---------------------------------------------------------------- the deck screen

local DeckScreen

local function deckScreen()
    if DeckScreen then return DeckScreen end
    local W = widgets()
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
            Edit = { { "Alt", "E" }, { "Alt", "3" } },
            Options = { { "M" }, { "Menu" } },
        }
        if W.Touch.on() then
            self.ges_events = { Swipe = { W.GestureRange:new{ ges = "swipe", range = function() return self.dimen end } } }
        end
        self:build()
    end

    function DeckScreen:build()
        local sw, sh = self.dimen.w, self.dimen.h
        local NoteBar = require("gzreader_notebar")
        local Notes = require("gzreader_notes")
        local cards = self.deck.cards
        self.index = math.max(1, math.min(self.index, #cards))
        local card = cards[self.index]
        local margin = W.S(24)
        local inner = sw - 2 * margin
        local bar = self:topBar(sw, Notes)
        local g = W.VerticalGroup:new{ align = "center" }
        local function add(w) g[#g + 1] = w end
        add(bar)
        add(W.VerticalSpan:new{ width = W.S(12) })
        -- the rest of the note: its first lines, small (the heading is the bar's name)
        local rest = Deck.restLines(self.deck.rest)
        if rest[1] and NoteBar.nameOf(rest[1]) == self.bar_title then table.remove(rest, 1) end
        if #rest > 0 then
            add(fitText(W, { text = table.concat(rest, "\n"), face = W.Font:getFace("cfont", 16), width = inner,
                fgcolor = W.Blitbuffer.COLOR_DARK_GRAY }, W.S(64)))
            add(W.VerticalSpan:new{ width = W.S(8) })
        end
        local foot_h = W.Touch.on() and W.S(150) or W.S(80)
        local used = 0
        for _i, w in ipairs(g) do used = used + w:getSize().h end
        local card_w = math.min(inner, W.S(640))
        local card_h = math.max(W.S(200), math.min(sh - used - foot_h - W.S(24), math.floor(card_w * 0.9)))
        -- the card: QUESTION or ANSWER over it, the words in the middle, "Tap to turn over" under
        local tw = card_w - W.S(64)
        local face = self.flipped and W.Font:getFace("cfont", #card.a > 160 and 20 or 24)
            or W.Font:getFace("NotoSans-Bold.ttf", #card.q > 160 and 22 or 28)
        local side = self.flipped and _("ANSWER") or _("QUESTION")
        local turn = W.Touch.on() and _("Tap to turn over") or _("Press: turn over")
        local text_h = card_h - W.S(130)
        local words = fitText(W, { text = Deck.plain(self.flipped and card.a or card.q), face = face, width = tw,
            alignment = "center" }, text_h)
        local inside = W.VerticalGroup:new{ align = "center",
            caption(W, side, tw), W.VerticalSpan:new{ width = W.S(20) },
            W.CenterContainer:new{ dimen = W.Geom:new{ w = tw, h = text_h }, words },
            W.VerticalSpan:new{ width = W.S(16) },
            W.TextWidget:new{ text = turn, face = W.Font:getFace("cfont", 14), fgcolor = W.Blitbuffer.COLOR_DARK_GRAY },
        }
        self.card_widget = tappable(W, cardWidget(W, card_w + (#cards > 1 and W.S(7) or 0), card_h, inside,
            { stack = #cards > 1, ruled = not self.flipped }), function() self:onFlip() end)
        add(self.card_widget)
        add(W.VerticalSpan:new{ width = W.S(16) })
        -- ◀  ● ○ ○  ▶
        local where = Deck.position(self.index, #cards)
        local function arrow(icon, fn)
            return W.Button:new{ icon = icon, icon_width = W.S(32), icon_height = W.S(32), bordersize = 0,
                enabled = #cards > 1, callback = fn, show_parent = self }
        end
        local nav = W.HorizontalGroup:new{ align = "center",
            arrow("chevron.left", function() self:onPrev() end),
            W.HorizontalSpan:new{ width = W.S(24) },
            W.TextWidget:new{ text = where, face = W.Font:getFace("cfont", 18), max_width = inner - W.S(160) },
            W.HorizontalSpan:new{ width = W.S(24) },
            arrow("chevron.right", function() self:onNext() end),
        }
        add(nav)
        if W.Touch.on() then
            add(W.VerticalSpan:new{ width = W.S(14) })
            add(W.Button:new{ text = _("Quiz me"), width = W.S(220), radius = W.S(8), bordersize = W.Size.border.thick,
                text_font_bold = true, callback = function() self:onQuiz() end, show_parent = self })
        else
            add(W.VerticalSpan:new{ width = W.S(10) })
            add(hintLine(W, W.Touch.keys()
                and _("\u{25C0} \u{25B6} cards     Press turn over     Q quiz me     Alt+E edit     M more     Back board")
                or _("\u{25C0} \u{25B6} cards     Press turn over     Menu: quiz me, edit     Back: board"), sw))
        end
        self[1] = W.FrameContainer:new{ width = sw, height = sh, padding = 0, bordersize = 0,
            background = W.Blitbuffer.COLOR_WHITE, g }
    end

    --- The opened note's top bar (gzreader_notes.lua NoteView:topBar), with how many cards:
    ---   ←  The deck's name                    📌  🗃  🗑  ⋮  [Edit]
    ---      when · its space · 12 cards
    function DeckScreen:topBar(sw, Notes)
        local NoteBar = require("gzreader_notebar")
        local Sticky = require("gzreader_sticky")
        local m = self.memo
        local hint = { Sticky.when(m.created) }
        local space = Notes.spaceTitle(self.plugin, m.space)
        if space then hint[#hint + 1] = T(_("in %1"), space) end
        if m.pinned then hint[#hint + 1] = _("pinned") end
        if m.pending then hint[#hint + 1] = _("not sent yet") end
        if m.archived then hint[#hint + 1] = _("archived") end
        local n = #self.deck.cards
        hint[#hint + 1] = n == 1 and _("1 card") or T(_("%1 cards"), n)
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
            back = function() self:onClose() end, icons = icons, action = action,
            tap = function(w, fn) return tappable(W, w, fn) end })
    end

    function DeckScreen:refresh(full)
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

    function DeckScreen:onQuiz()
        Deck.startQuiz(self.plugin, self.memo, self.deck.cards)
        return true
    end

    local NV = function() return require("gzreader_notes")._NoteView end
    function DeckScreen:onEdit() return NV().onEdit(self) end
    function DeckScreen:onPin() return NV().onPin(self) end
    function DeckScreen:onArchive(archived) return NV().onArchive(self, archived) end
    function DeckScreen:onDelete() return NV().onDelete(self) end

    function DeckScreen:onOptions()
        local Notes = require("gzreader_notes")
        local dialog
        local function run(fn) return function() W.UIManager:close(dialog); fn() end end
        local m = self.memo
        local rows = {}
        rows[#rows + 1] = { { text = _("Quiz me"), align = "left", callback = run(function() self:onQuiz() end) } }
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
        dialog = Notes.keyedDialog(_("Flashcards"), rows)
        return true
    end

    function DeckScreen:onClose(quiet)
        self.closed = true
        W.UIManager:close(self, "full")
        if quiet ~= true then require("gzreader_notes").reloadBoard(true) end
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

---------------------------------------------------------------- the quiz screen

local QuizScreen

local function quizScreen()
    if QuizScreen then return QuizScreen end
    local W = widgets()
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
        }
        self.state = Quiz.new(self.cards)
        self:build()
    end

    function QuizScreen:build()
        local sw, sh = self.dimen.w, self.dimen.h
        local s = self.state
        local margin = W.S(28)
        local inner = math.min(sw - 2 * margin, W.S(680))
        local g = W.VerticalGroup:new{ align = "center" }
        local function add(w) g[#g + 1] = w end
        self.picks = {}
        -- the top: ✕ and "Quiz · Card 3 of 12"
        local NoteBar = require("gzreader_notebar")
        local done = Quiz.finished(s)
        local title = done and _("Quiz") or T(_("Quiz \u{00B7} Card %1 of %2"), s.at, #s.queue)
        local bar = NoteBar.build{ width = sw, height = NoteBar.height(), title = title, hint = self.deck_name,
            back = W.Touch.on() and function() self:onClose() end or nil, back_icon = "close",
            note = not W.Touch.on() and _("Back: stop") or nil,
            tap = function(w, fn) return tappable(W, w, fn) end }
        add(bar)
        add(W.VerticalSpan:new{ width = W.S(14) })
        -- how far: a bar
        local Bar = W.WidgetContainer:extend{}
        local frac = #s.queue > 0 and math.min(1, (s.at - 1) / #s.queue) or 1
        function Bar:getSize() return W.Geom:new{ w = inner, h = W.S(10) } end
        function Bar:paintTo(bb, x, y)
            local h = W.S(10)
            bb:paintRoundedRect(x, y, inner, h, W.Blitbuffer.COLOR_LIGHT_GRAY, math.floor(h / 2))
            local fw = math.floor(inner * frac)
            if fw > 0 then W.GC.rounded(bb, x, y, fw, h, "#1c7ed6", W.Blitbuffer.COLOR_BLACK, math.floor(h / 2)) end
        end
        add(Bar:new{})
        add(W.VerticalSpan:new{ width = W.S(18) })
        if done then return self:buildEnd(g, sw, sh, inner) end
        local t = Quiz.turn(s)
        local choose = #t.options > 0
        if self.note and s.at == 1 then
            add(W.TextBoxWidget:new{ text = self.note, face = W.Font:getFace("cfont", 15), width = inner,
                fgcolor = W.Blitbuffer.COLOR_DARK_GRAY })
            add(W.VerticalSpan:new{ width = W.S(10) })
        end
        -- the card: its question, and its answer once turned over (no answers to choose from)
        local tw = inner - W.S(48)
        local q = fitText(W, { text = Deck.plain(t.card.q), face = W.Font:getFace("NotoSans-Bold.ttf", #t.card.q > 140 and 21 or 25),
            width = tw, alignment = "center" }, choose and W.S(150) or W.S(180))
        local inside = W.VerticalGroup:new{ align = "center", caption(W, _("QUESTION"), tw), W.VerticalSpan:new{ width = W.S(12) },
            W.CenterContainer:new{ dimen = W.Geom:new{ w = tw, h = q:getSize().h }, q } }
        if not choose and s.revealed then
            local a = fitText(W, { text = Deck.plain(t.card.a), face = W.Font:getFace("cfont", #t.card.a > 160 and 19 or 22),
                width = tw, alignment = "center" }, W.S(220))
            inside[#inside + 1] = W.VerticalSpan:new{ width = W.S(18) }
            inside[#inside + 1] = caption(W, _("ANSWER"), tw)
            inside[#inside + 1] = W.VerticalSpan:new{ width = W.S(10) }
            inside[#inside + 1] = W.CenterContainer:new{ dimen = W.Geom:new{ w = tw, h = a:getSize().h }, a }
        end
        local ch = inside:getSize().h + W.S(48)
        add(cardWidget(W, inner, ch, inside, {}))
        add(W.VerticalSpan:new{ width = W.S(18) })
        if choose then
            self:buildChoices(g, t, inner)
        else
            self:buildFlip(g, inner)
        end
        if not W.Touch.on() then
            local h = choose and (s.picked and _("Press: next card") or (W.Touch.keys()
                    and T(_("%1\u{2013}%2 or \u{25B2}\u{25BC} Press: choose"), Deck.KEYS[1], Deck.KEYS[#t.options]) or _("\u{25B2}\u{25BC} Press: choose")))
                or (s.revealed and _("\u{25C0} Again     \u{25B6} Got it") or _("Press: show answer"))
            add(hintLine(W, h .. "     " .. _("Back: stop"), sw))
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
            local text_w = inner - W.S(40) - (key and W.S(40) or 0)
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
            local box = W.FrameContainer:new{ padding = W.S(12), padding_left = W.S(16), bordersize = 0, background = nil, row }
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
        if s.picked then
            local right = t.options[s.picked] == t.card.a
            g[#g + 1] = W.VerticalSpan:new{ width = W.S(4) }
            local said = W.TextWidget:new{ text = right and _("Right!") or _("Not quite."), face = W.Font:getFace("NotoSans-Bold.ttf", 20),
                fgcolor = W.GC.ink(right and "#2b8a3e" or "#c92a2a") or W.Blitbuffer.COLOR_BLACK }
            if W.Touch.on() then
                g[#g + 1] = W.HorizontalGroup:new{ align = "center", said, W.HorizontalSpan:new{ width = W.S(40) },
                    W.Button:new{ text = _("Next card"), width = W.S(200), radius = W.S(8), bordersize = W.Size.border.thick,
                        text_font_bold = true, callback = function() self:onPress() end, show_parent = self } }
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
            g[#g + 1] = W.Button:new{ text = _("Show answer"), width = math.min(inner, W.S(300)), radius = W.S(8),
                bordersize = W.Size.border.thick, text_font_bold = true, callback = function() self:onPress() end, show_parent = self }
            return
        end
        local bw = math.floor((math.min(inner, W.S(520)) - W.S(20)) / 2)
        g[#g + 1] = W.HorizontalGroup:new{ align = "center",
            W.Button:new{ text = _("Again"), width = bw, radius = W.S(8), callback = function() self:onAgain() end, show_parent = self },
            W.HorizontalSpan:new{ width = W.S(20) },
            W.Button:new{ text = _("Got it"), width = bw, radius = W.S(8), bordersize = W.Size.border.thick, text_font_bold = true,
                callback = function() self:onGotIt() end, show_parent = self },
        }
    end

    function QuizScreen:buildEnd(g, sw, sh, inner)
        local s = self.state
        g[#g + 1] = W.VerticalSpan:new{ width = W.S(60) }
        g[#g + 1] = W.TextBoxWidget:new{ text = T(_("You got %1 of %2 right the first time."), s.right, s.total),
            face = W.Font:getFace("NotoSans-Bold.ttf", 26), width = inner, alignment = "center" }
        g[#g + 1] = W.VerticalSpan:new{ width = W.S(40) }
        if W.Touch.on() then
            local bw = math.floor((math.min(inner, W.S(520)) - W.S(20)) / 2)
            g[#g + 1] = W.HorizontalGroup:new{ align = "center",
                W.Button:new{ text = _("Back to the deck"), width = bw, radius = W.S(8), callback = function() self:onClose() end, show_parent = self },
                W.HorizontalSpan:new{ width = W.S(20) },
                W.Button:new{ text = _("Quiz again"), width = bw, radius = W.S(8), bordersize = W.Size.border.thick, text_font_bold = true,
                    callback = function() self:again() end, show_parent = self },
            }
        else
            g[#g + 1] = hintLine(W, _("Press: quiz again     Back: the deck"), sw)
        end
        self[1] = W.FrameContainer:new{ width = sw, height = sh, padding = 0, bordersize = 0,
            background = W.Blitbuffer.COLOR_WHITE, g }
    end

    function QuizScreen:redraw(how)
        self:build()
        W.UIManager:setDirty(self, how or "partial")
    end

    function QuizScreen:again()
        self.state = Quiz.new(self.cards)
        self.focus = nil
        self:redraw("full")
    end

    function QuizScreen:finishIfDone()
        if Quiz.finished(self.state) then
            Log.info("flashcards: a deck quiz of", self.state.total, "cards,", self.state.right, "right first time")
        end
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
        self:finishIfDone()
        self:redraw()
        return true
    end

    function QuizScreen:mark(knew)
        local s = self.state
        local t = Quiz.turn(s)
        if not t or #t.options > 0 or not s.revealed then return true end
        Quiz.mark(s, knew)
        Quiz.next(s)
        self:finishIfDone()
        self:redraw()
        return true
    end
    function QuizScreen:onAgain() return self:mark(false) end
    function QuizScreen:onGotIt() return self:mark(true) end

    function QuizScreen:onClose()
        W.UIManager:close(self, "full")
        return true
    end

    require("gzreader_rotation").follow(QuizScreen, function(v)
        v.dimen = W.Geom:new{ x = 0, y = 0, w = W.Screen:getWidth(), h = W.Screen:getHeight() }
        v:build()
    end)
    return QuizScreen
end

--- Quiz on note `m`'s cards: with the fork's answer choices when it can write them
--- (a window waits for them, with Start without them), else turned over by hand.
function Deck.startQuiz(plugin, m, cards)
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
        local v = quizScreen():new{ cards = with, deck_name = name, note = Deck.whyPlain(why), ai_note = any }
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
