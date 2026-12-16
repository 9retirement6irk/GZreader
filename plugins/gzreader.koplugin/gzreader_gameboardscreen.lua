--[[--
The game board's screens (its puzzles, themes and records:
gzreader_gameboard.lua).

- On Home's shelf (ZenOS's shelf.lua asks through __GZ_SHELF_GAMES): a game
  box standing on its side among the books, beside the daily paper;
  picked, it turns to show its lid (a grid, the name, how far you are);
  a second tap or Press opens it.
- The board: a card for each game (crossword, word search, scramble, maze,
  bingo, mosaic, mancala, word tiles, mahjong, hangman, battleship), Achievements and History. A card pressed:
  its menu (Continue, Your online games, Theme…, New game with friends…, Open game, New game vs computer, Cancel:
  Screen_.gameMenu); a word game's theme can be today's paper. Touch: tap. Keys: the 5-way moves, Press
  opens, Back closes, Menu: the quick panel.
]]

local Blitbuffer = require("ffi/blitbuffer")
-- (a disc a row at a time: gzreader_gamecolour.lua)
local function fillDisc(...) return require("gzreader_gamecolour").disc(...) end
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local function Board() return require("gzreader_gameboard") end
local function Pz() return require("gzreader_puzzles") end
local function PzScreen() return require("gzreader_puzzlescreen") end

local Screen_ = {}

local function face(file, size, fallback)
    local ok, f = pcall(Font.getFace, Font, file, size)
    if ok and f then return f end
    return Font:getFace(fallback or "smallinfofont", size)
end

--- A widget painted by hand, `w` × `h`.
local function drawn(w, h, paint)
    local Widget = require("ui/widget/widget")
    local wd = Widget:new{ dimen = Geom:new{ w = w, h = h } }
    wd.getSize = function() return Geom:new{ w = w, h = h } end
    wd.paintTo = function(self_, bb, x, y)
        self_.dimen.x, self_.dimen.y = x, y
        paint(bb, x, y)
    end
    return wd
end

---------------------------------------------------------------- what the board says

--- How a game stands: "none" (never begun: a word game has no theme yet),
--- "chosen" (a theme, not begun), "started" or "done"; and what it's on
--- (a word game's theme).
function Screen_.standing(plugin, kind)
    local B = Board()
    if kind == "bingo" then
        local ok, b = pcall(function() return require("gzreader_bingo").state(plugin) end)
        if not ok then return "none" end
        if b.won then return "done" end
        return (b.called or 0) > 0 and "started" or "none"
    end
    if kind == "mosaic" then
        local ok, g = pcall(function() return select(2, require("gzreader_mosaic").state(plugin)) end)
        if not ok then return "none" end
        if g.over then return "done" end
        local begun = g.round > 1 or #g.players[1].floor > 0
        for r = 1, 5 do if g.players[1].rows[r].count > 0 then begun = true end end
        return begun and "started" or "none"
    end
    if kind == "mancala" then
        local ok, g = pcall(function() return select(2, require("gzreader_mancala").state(plugin)) end)
        if not ok then return "none" end
        if g.over then return "done" end
        return require("gzreader_mancala").begun(g) and "started" or "none"
    end
    if kind == "wordtiles" then
        local ok, g = pcall(function() return select(2, require("gzreader_wordtiles").state(plugin)) end)
        if not ok then return "none" end
        if g.over then return "done" end
        return require("gzreader_wordtiles").begun(g) and "started" or "none"
    end
    if kind == "mahjong" then
        local ok, g = pcall(function() return select(2, require("gzreader_mahjong").state(plugin)) end)
        if not ok then return "none" end
        if g.over then return "done" end
        return require("gzreader_mahjong").begun(g) and "started" or "none"
    end
    if kind == "hangman" then
        local ok, k = pcall(function() return select(2, require("gzreader_hangman").state(plugin)) end)
        if not ok then return "none" end
        if k.g.over then return "done" end
        return require("gzreader_hangman").begun(k) and "started" or "none"
    end
    if kind == "hive" or kind == "square" then
        -- (made from the word lists, which may not be on the device yet: nothing is made just to draw the card)
        local kept = Board().store(plugin)[kind]
        local k = type(kept) == "table" and kept.game or nil
        if type(k) ~= "table" then return "none" end
        if k.over then return "done" end
        local n = kind == "hive" and k.found or k.words
        return (type(n) == "table" and #n > 0) and "started" or "none"
    end
    if kind == "pattern" or kind == "triangles" then
        local Mod = require(kind == "pattern" and "gzreader_patterntiles" or "gzreader_triangles")
        local ok, k = pcall(function() return select(2, Mod.state(plugin)) end)
        if not ok then return "none" end
        if k.over then return "done" end
        return Mod.begun(k) and "started" or "none"
    end
    if kind == "wordguess" or kind == "groups" then
        local Mod = require(kind == "wordguess" and "gzreader_wordguess" or "gzreader_groups")
        local ok, k = pcall(function() return select(2, Mod.state(plugin)) end)
        if not ok then return "none" end
        if k.over then return "done" end
        return Mod.begun(k) and "started" or "none"
    end
    if kind == "battleship" then
        local ok, g = pcall(function() return select(2, require("gzreader_battleship").state(plugin)) end)
        if not ok then return "none" end
        if g.over then return "done" end
        return require("gzreader_battleship").begun(g) and "started" or "none"
    end
    local how, set = B.progress(plugin, kind)
    return how, set and B.WORD_GAMES[kind] and tostring(set.title or "") or nil
end

--- The games with a table of their own (no puzzle set): their rules and their screen.
Screen_.TABLES = {
    bingo = { "gzreader_bingo", "gzreader_bingoscreen" },
    mosaic = { "gzreader_mosaic", "gzreader_mosaicscreen" },
    mancala = { "gzreader_mancala", "gzreader_mancalascreen" },
    wordtiles = { "gzreader_wordtiles", "gzreader_wordtilesscreen" },
    mahjong = { "gzreader_mahjong", "gzreader_mahjongscreen" },
    hangman = { "gzreader_hangman", "gzreader_hangmanscreen" },
    battleship = { "gzreader_battleship", "gzreader_battleshipscreen" },
    wordguess = { "gzreader_wordguess", "gzreader_wordguessscreen" },
    groups = { "gzreader_groups", "gzreader_groupsscreen" },
    hive = { "gzreader_hive", "gzreader_hivescreen" },
    square = { "gzreader_lettersquare", "gzreader_lettersquarescreen" },
    pattern = { "gzreader_patterntiles", "gzreader_patterntilesscreen" },
    triangles = { "gzreader_triangles", "gzreader_trianglesscreen" },
}

--- Every game on the board, in its order.
Screen_.GAMES = { "cross", "words", "scramble", "maze", "sudoku", "bingo", "mosaic", "mancala", "wordtiles", "mahjong", "hangman", "battleship", "wordguess", "groups",
    "hive", "square", "pattern", "triangles" }
-- (eighteen, over two pages of twelve: Screen_.onPage)
Screen_.COLUMNS = 4
-- The games are dealt out over pages of three rows of four (the owner asked for more games than one page holds, 2026-12-15;
-- a fifth row doesn't fit a Kindle 3). A swipe, the arrows beside GAMES or the page keys turn the page.
Screen_.ROWS = 3
Screen_.page_no = 1 -- (the page showing: kept while GZreader runs, so coming back from a game shows the same one)

function Screen_.perPage() return Screen_.COLUMNS * Screen_.ROWS end
function Screen_.pages() return math.max(1, math.ceil(#Screen_.GAMES / Screen_.perPage())) end

--- The games on page `n` (1-based; out of range: the nearest page), and that page's number.
function Screen_.onPage(n)
    n = math.max(1, math.min(Screen_.pages(), tonumber(n) or 1))
    local out = {}
    for i = (n - 1) * Screen_.perPage() + 1, math.min(#Screen_.GAMES, n * Screen_.perPage()) do out[#out + 1] = Screen_.GAMES[i] end
    return out, n
end

--- The page a game is on (nil: not a game on the board).
function Screen_.pageOf(kind)
    for i, k in ipairs(Screen_.GAMES) do
        if k == kind then return math.floor((i - 1) / Screen_.perPage()) + 1 end
    end
end

function Screen_.gameName(kind)
    if kind == "bingo" then return _("Bingo") end
    if kind == "mosaic" then return _("Mosaic") end
    if kind == "mancala" then return _("Mancala") end
    if kind == "wordtiles" then return _("Word Tiles") end
    if kind == "mahjong" then return _("Mahjong") end
    if kind == "hangman" then return _("Hangman") end
    if kind == "battleship" then return _("Battleship") end
    if kind == "wordguess" then return _("Five Letters") end
    if kind == "groups" then return _("Groups of Four") end
    if kind == "hive" then return _("Spelling Hive") end
    if kind == "square" then return _("Letter Square") end
    if kind == "pattern" then return _("Pattern Tiles") end
    if kind == "triangles" then return _("Triangles") end
    if kind == "challenge" then return _("Challenge") end
    return PzScreen().tabLabel(kind)
end

--- How many games have one going (begun, not finished).
function Screen_.inPlay(plugin)
    local n = 0
    for _i, kind in ipairs(Screen_.GAMES) do
        if Screen_.standing(plugin, kind) == "started" then n = n + 1 end
    end
    return n
end

--- The mark on a game's card: "open" while a game is going; none before it's
--- begun and none once it's finished.
function Screen_.cardMark(how)
    return how == "started" and "open" or nil
end

--- The "play" mark's rows, round (0, 0): a triangle pointing right, `size`
--- high, as { x, y, w } (one pixel row each).
function Screen_.playMark(size)
    local half = math.max(2, math.floor(size / 2))
    local wide = math.max(2, math.floor(half * 1.6))
    local left = -math.floor(wide * 0.4)
    local rows = {}
    for dy = -half, half do
        local w = math.floor(wide * (half - math.abs(dy)) / half + 0.5)
        if w > 0 then rows[#rows + 1] = { x = left, y = dy, w = w } end
    end
    return rows
end

--- The line under a game's name on its card.
function Screen_.cardNote(how, theme)
    if how == "started" then return theme and T(_("%1 · started"), theme) or _("Started") end
    if how == "done" then return theme and T(_("%1 · done"), theme) or _("Done") end
    if how == "chosen" then return theme end
    return nil
end

--- The lid's lines: { "2 games going", "14 finished", "★ 3/25" }.
function Screen_.lidLines(plugin)
    local B = Board()
    local going = Screen_.inPlay(plugin)
    local an = select(2, B.achievements(plugin))
    return {
        going == 1 and _("1 game going") or T(_("%1 games going"), going),
        T(_("%1 finished"), B.store(plugin).stats.total or 0),
        T("\u{2605} %1/%2", an, #B.ACHIEVEMENTS),
    }
end

---------------------------------------------------------------- on Home's shelf

function Screen_.spineWidth(area_h) return math.max(26, math.floor(area_h * 0.22)) end
function Screen_.spineHeight(area_h) return math.floor(area_h * 0.86) end
function Screen_.lidSize(area_h)
    local h = math.floor(area_h * 0.8)
    return math.floor(h * 0.82), h
end

--- The game box among Home's books: { spine, spine_w, h, face, face_w,
--- face_h, open } or nil (the board is off).
function Screen_.shelfItem(plugin, ctx, area_h)
    if not Board().enabled(plugin) then return nil end
    local TextWidget = require("ui/widget/textwidget")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local Screen = Device.screen
    local S = function(n) return Screen:scaleBySize(n) end

    -- the lid, when it's picked: a crossword's corner, the name, how far you are
    local w, h = Screen_.lidSize(area_h)
    local pad = S(5)
    local inner = w - pad * 2
    local lines = {}
    pcall(function() lines = Screen_.lidLines(plugin) end)
    local name
    for size = 13, 6, -1 do
        if name then name:free() end
        name = TextWidget:new{ text = _("Game Board"), face = face("NotoSerif-Bold.ttf", size, "smallinfofontbold") }
        if name:getSize().w <= inner then break end
    end
    name:setMaxWidth(inner)
    local info = TextBoxWidget:new{ text = table.concat(lines, "\n"), face = face("NotoSans-Regular.ttf", 6, "smallinfofont"),
        width = inner, alignment = "center" }
    local lid = drawn(w, h, function(bb, x, y)
        bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
        bb:paintBorder(x, y, w, h, math.max(2, S(2)), Blitbuffer.COLOR_BLACK)
        -- a grid of squares, some black, a few with letters' strokes
        local grid_h = h - pad * 3 - name:getSize().h - info:getSize().h
        local n = 6
        local cell = math.max(3, math.floor(math.min(inner, grid_h) / n))
        local gx, gy = x + math.floor((w - cell * n) / 2), y + pad
        local blacks = { [2] = true, [5] = true, [9] = true, [13] = true, [16] = true, [20] = true, [23] = true, [27] = true, [31] = true, [34] = true }
        for i = 0, n * n - 1 do
            local cx, cy = gx + (i % n) * cell, gy + math.floor(i / n) * cell
            if blacks[i] then bb:paintRect(cx, cy, cell, cell, Blitbuffer.COLOR_BLACK)
            else
                bb:paintBorder(cx, cy, cell + 1, cell + 1, 1, Blitbuffer.COLOR_DARK_GRAY)
                if (i * 7) % 5 == 0 then bb:paintRect(cx + math.floor(cell / 3), cy + math.floor(cell / 3), math.max(1, math.floor(cell / 3)), math.max(1, math.floor(cell / 3)), Blitbuffer.gray(0.5)) end
            end
        end
        local ny = gy + cell * n + pad
        bb:paintRect(x + pad, ny - math.floor(pad / 2), inner, 1, Blitbuffer.COLOR_BLACK)
        name:paintTo(bb, x + math.floor((w - name:getSize().w) / 2), ny)
        info:paintTo(bb, x + pad, ny + name:getSize().h + math.floor(pad / 2))
    end)
    lid.free = function() name:free(); info:free() end

    -- on its side: the box's edge, dark, chequered at both ends, its name along it
    local spine_w, spine_h = Screen_.spineWidth(area_h), Screen_.spineHeight(area_h)
    local spine_bb
    local spine = drawn(spine_w, spine_h, function(bb, x, y)
        if not spine_bb then
            local L = spine_h
            local lying = Blitbuffer.new(L, spine_w, Blitbuffer.TYPE_BB8)
            lying:fill(Blitbuffer.gray(0.82))
            local edge = math.max(2, S(2))
            -- the lid's rim (lighter) over the box's side
            lying:paintRect(0, 0, L, math.max(2, math.floor(spine_w * 0.18)), Blitbuffer.gray(0.6))
            lying:paintRect(0, math.max(2, math.floor(spine_w * 0.18)), L, 1, Blitbuffer.COLOR_BLACK)
            -- chequers at both ends
            local sq = math.max(3, math.floor(spine_w / 4))
            local band = sq * 2
            for e = 0, 1 do
                local x0 = e == 0 and edge * 2 or (L - edge * 2 - band)
                for c = 0, 1 do
                    for r = 0, math.floor(spine_w / sq) do
                        local yy = math.max(2, math.floor(spine_w * 0.18)) + 2 + r * sq
                        if yy + sq <= spine_w - edge and (c + r) % 2 == 0 then
                            lying:paintRect(x0 + c * sq, yy, sq, sq, Blitbuffer.COLOR_WHITE)
                        end
                    end
                end
            end
            -- the name, white, as big as fits
            local room_h = spine_w - math.max(2, math.floor(spine_w * 0.18)) - S(4)
            local room_w = L - band * 2 - S(24)
            local title
            for size = 16, 6, -1 do
                if title then title:free() end
                title = TextWidget:new{ text = _("GAME BOARD"), face = face("NotoSans-Bold.ttf", size, "smallinfofontbold"), fgcolor = Blitbuffer.COLOR_WHITE }
                if title:getSize().h <= room_h and title:getSize().w <= room_w then break end
            end
            local ts = title:getSize()
            local ty = math.max(2, math.floor(spine_w * 0.18)) + math.floor((spine_w - math.max(2, math.floor(spine_w * 0.18)) - ts.h) / 2)
            title:paintTo(lying, math.floor((L - ts.w) / 2), ty)
            title:free()
            lying:paintBorder(0, 0, L, spine_w, 1, Blitbuffer.COLOR_BLACK)
            spine_bb = lying:rotatedCopy(270)
            lying:free()
        end
        bb:blitFrom(spine_bb, x, y, 0, 0, spine_w, spine_h)
        if Screen_.home then Screen_.home.spine_at = { x = x, y = y, w = spine_w, h = spine_h } end
    end)
    spine.free = function() if spine_bb then spine_bb:free(); spine_bb = nil end end
    Screen_.home = { menu = ctx and ctx.menu }
    return { spine = spine, spine_w = spine_w, h = spine_h, face = lid, face_w = w, face_h = h,
        open = function() Screen_.show(plugin) end }
end

--- Home again (the lid shows how far you are).
function Screen_.redrawHome()
    pcall(function() require("common/gz_view").redrawHome() end)
end

---------------------------------------------------------------- choosing a theme

--- The themes on offer for a word game: { { text, enabled, set = function()
--- → set or nil, menu } }. Its last theme again first (when it has one),
--- then today's paper.
function Screen_.themeChoices(plugin, kind)
    local B = Board()
    local W = require("gzreader_gamewords")
    local st = B.store(plugin)
    local out = {}
    local last = kind and B.playing(plugin, kind) or nil
    if last then
        out[#out + 1] = { text = T(_("Again: %1"), tostring(last.title or "")), enabled = true, set = function() return B.againSet(plugin, kind) end }
    end
    local paper = B.paperSet()
    out[#out + 1] = {
        text = paper and _("Today's paper") or _("Today's paper (open the daily paper first, to fetch it)"),
        enabled = paper ~= nil, set = function() return B.paperSet() end,
    }
    local first = st.books[1]
    out[#out + 1] = {
        text = first and T(_("From %1"), first.title or "?") or _("From your book (close a book you've read a few pages of first)"),
        enabled = first ~= nil, set = function() return B.bookSet(plugin, first and first.key) end,
    }
    if #st.books > 1 then
        out[#out + 1] = { text = _("From another book…"), enabled = true, menu = "books" }
        out[#out + 1] = { text = T(_("From your books (%1 of them)"), #st.books), enabled = true, set = function() return B.booksSet(plugin) end }
    end
    local season = W.season(tonumber(os.date("%m")))
    out[#out + 1] = { text = T(_("This season: %1"), season.title), enabled = true, set = function() return B.seasonSet() end }
    out[#out + 1] = { text = _("A category…"), enabled = true, menu = "categories" }
    out[#out + 1] = { text = _("Another season…"), enabled = true, menu = "seasons" }
    out[#out + 1] = { text = _("A bit of everything"), enabled = true, set = function() return B.mixSet() end }
    out[#out + 1] = { text = _("The dictionary…"), enabled = true, menu = "dictionary" }
    -- (your flashcards: the answers to find, the questions the clues)
    local decks = B.flashcardDecks()
    out[#out + 1] = {
        text = #decks > 0 and _("A flashcard deck…") or _("A flashcard deck (make one in a book, or tag a note #flashcards)"),
        enabled = #decks > 0, menu = "flashcards",
    }
    local okai, ready = pcall(function() return require("gzreader_ai").ready(plugin) end)
    out[#out + 1] = {
        text = okai and ready and _("Generate a theme with AI…") or _("Generate a theme with AI (set up AI first: Settings → Accounts and services)"),
        enabled = okai and ready == true, menu = "ai",
    }
    return out
end

--- Ask which theme a word game is to be played on, start it on that, then after().
function Screen_.chooseTheme(plugin, kind, after)
    local ButtonDialog = require("ui/widget/buttondialog")
    local B = Board()
    local W = require("gzreader_gamewords")
    local dialog
    local function put(set)
        if dialog then UIManager:close(dialog) end
        if set and B.start(plugin, kind, set) then
            if after then after() end
        elseif not set then
            UIManager:show(require("ui/widget/infomessage"):new{ text = _("That theme has no words just now. The game keeps the one it has."), timeout = 4 })
        end
    end
    local function list(title, items)
        local rows = {}
        for _i, it in ipairs(items) do rows[#rows + 1] = { { text = it.text, enabled = it.enabled ~= false, callback = it.callback } } end
        rows[#rows + 1] = { { text = _("Cancel"), callback = function() UIManager:close(dialog) end } }
        if dialog then UIManager:close(dialog) end
        dialog = ButtonDialog:new{ title = title, title_align = "center", buttons = rows }
        UIManager:show(dialog)
    end
    local function themes(season)
        local items = {}
        for _i, t in ipairs(season and {} or W.categories()) do
            items[#items + 1] = { text = t.title, callback = function() put(B.categorySet(t.id)) end }
        end
        if season then
            for _i, t in ipairs(W.THEMES) do
                if t.season then items[#items + 1] = { text = t.title, callback = function() put(B.categorySet(t.id)) end } end
            end
        end
        list(season and _("A season") or _("A category"), items)
    end
    local function dictionary()
        list(_("Words from the dictionary"), {
            -- (its word lists aren't in GZreader's packages: downloaded the first time)
            { text = _("Everyday words"), callback = function() require("gzreader_assets").ensure("game-words", function() put(B.dictionarySet("easy")) end) end },
            { text = _("Harder words"), callback = function() require("gzreader_assets").ensure("game-words", function() put(B.dictionarySet("hard")) end) end },
        })
    end
    local function flashcards()
        local items = {}
        for _i, d in ipairs(B.flashcardDecks()) do
            local n = #d.entries
            local enough = n >= B.DECK_MIN
            items[#items + 1] = { text = enough and T(_("%1 (%2 words)"), d.title, n)
                    or T(_("%1 (only %2 one-word answers)"), d.title, n),
                enabled = enough, callback = function() put(B.flashcardSet(d.id)) end }
        end
        list(_("A flashcard deck: its answers to find, its questions the clues"), items)
    end
    local function books()
        local items = {}
        for _i, b in ipairs(B.store(plugin).books) do
            items[#items + 1] = { text = tostring(b.title or "?"), callback = function() put(B.bookSet(plugin, b.key)) end }
        end
        list(_("A book"), items)
    end
    -- Generate a theme: a box to tell the AI what theme to make (the owner,
    -- 2026-11-30); left empty, a theme your books share, as before.
    local function ai()
        if dialog then UIManager:close(dialog); dialog = nil end
        Screen_.askWish(plugin, kind, after)
    end
    local items = {}
    for _i, c in ipairs(Screen_.themeChoices(plugin, kind)) do
        items[#items + 1] = { text = c.text, enabled = c.enabled, callback = function()
            if c.menu == "categories" then return themes(false) end
            if c.menu == "seasons" then return themes(true) end
            if c.menu == "books" then return books() end
            if c.menu == "dictionary" then return dictionary() end
            if c.menu == "flashcards" then return flashcards() end
            if c.menu == "ai" then return ai() end
            put(c.set())
        end }
    end
    list(T(_("%1: choose a theme"), Screen_.gameName(kind)), items)
end

--- Generate a theme: the box to tell the AI what theme to make (what was
--- asked last time in it); Generate asks (Screen_.generate).
function Screen_.askWish(plugin, kind, after)
    local B = Board()
    local InputDialog = require("ui/widget/inputdialog")
    local box
    box = InputDialog:new{
        title = _("Generate a theme"),
        description = _("Tell the AI what to make a theme of. Leave it empty for a theme the books you've been reading share."),
        input = B.store(plugin).ai_wish or "",
        input_hint = _("e.g. ocean animals, 1920s Paris, things in a kitchen"),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(box) end },
            { text = _("Generate"), is_enter_default = true, callback = function()
                local wish = B.wish(box:getInputText())
                UIManager:close(box)
                B.store(plugin).ai_wish = wish
                Screen_.generate(plugin, kind, wish, after)
            end },
        } },
    }
    UIManager:show(box)
    box:onShowKeyboard()
    return box
end

--- What's shown when the AI sent no theme: `name` (the AI's), `why`, what it
--- `said` instead (Board.aiSaid), whether something was typed (`wish`). Pure.
function Screen_.noThemeText(name, why, said, wish)
    if why == "no books" then return _("No books to find a theme in yet. Type what theme you'd like instead.") end
    local text = T(_("%1 didn't send a theme: %2"), name, tostring(why or _("no answer")))
    if said then text = text .. "\n\n" .. T(_("It said: %1"), said) end
    if wish then text = text .. "\n\n" .. _("Try again, or try other words in Generate a theme.") end
    return text
end

--- Ask the AI for a theme (`wish`, or one your books share), start `kind` on it, then after().
function Screen_.generate(plugin, kind, wish, after)
    local B = Board()
    local InfoMessage = require("ui/widget/infomessage")
    local name = require("gzreader_ai").name(require("gzreader_ai").provider(plugin))
    local waiting = InfoMessage:new{ text = wish and T(_("Asking %1 for a theme: %2…"), name, wish) or T(_("Asking %1 for a theme your books share…"), name) }
    UIManager:show(waiting)
    B.askAI(plugin, function(set, why, said)
        UIManager:close(waiting)
        if not set then
            UIManager:show(InfoMessage:new{ text = Screen_.noThemeText(name, why, said, wish) })
            return
        end
        B.start(plugin, kind, set)
        UIManager:show(InfoMessage:new{ text = T(_("The theme: %1"), set.title) .. "\n\n" .. _("An AI chose these words and clues. They can be wrong."), timeout = 4 })
        if after then after() end
    end, nil, wish)
end

-- (the games that can be played with people on a hub: their room module and screen)
Screen_.HUB_GAMES = {
    bingo = { room = "gzreader_bingoroom", screen = "gzreader_bingoscreen", title = _("Bingo") },
    mancala = { room = "gzreader_mancalaroom", screen = "gzreader_mancalascreen", title = _("Mancala") },
    wordtiles = { room = "gzreader_wordtilesroom", screen = "gzreader_wordtilesscreen", title = _("Word Tiles") },
    mosaic = { room = "gzreader_mosaicroom", screen = "gzreader_mosaicscreen", title = _("Mosaic") },
    hangman = { room = "gzreader_hangmanroom", screen = "gzreader_hangmanscreen", title = _("Hangman") },
    battleship = { room = "gzreader_battleshiproom", screen = "gzreader_battleshipscreen", title = _("Battleship") },
    -- (the same puzzle for friends, each on their own Kindle: gzreader_challenge.lua; no card of its own)
    challenge = { room = "gzreader_challenge", screen = "gzreader_challenge", title = _("Challenge") },
}

--- What a game's "on your own" new game says: against the computer, or just a new one.
function Screen_.aloneText(kind)
    if kind == "mancala" or kind == "wordtiles" or kind == "mosaic" or kind == "battleship" then return _("New game vs computer") end
    if kind == "hangman" then return _("New game on my own") end
    if kind == "bingo" then return _("New game on my own") end
    return _("New game")
end

--- The one menu a game opens with, from its card or its New game:
---   Continue (`h.continue`, when one's going), Your online games (every game on the hub: gzreader_gamefriends.lua),
---   Theme… (`h.pick`, the word games), New game with friends… and Open game (`h.room(room)`, on a device joined to a hub),
---   Hand this Kindle to a friend… / Play as <you> again, New game vs computer (`h.alone`), Cancel.
--- `h.how`/`h.theme`: how the game stands and what it's on (for the title).
--- Choose how hard a game is: Easy, Normal or Hard, each with what it means for this game.
--- A game that's going keeps its level; the next new one takes this. Back to the game's menu after.
function Screen_.askLevel(plugin, kind, h)
    local Level = require("gzreader_gamelevel")
    local now = Level.of(plugin, kind)
    local dialog
    local buttons = {}
    for _i, level in ipairs(Level.LEVELS) do
        buttons[#buttons + 1] = { { text = (level == now and "\u{2713} " or "") .. Level.name(level) .. ": " .. Level.note(kind, level), callback = function()
            UIManager:close(dialog)
            Level.set(plugin, kind, level)
            Screen_.gameMenu(plugin, kind, h)
        end } }
    end
    buttons[#buttons + 1] = { { text = _("Cancel"), callback = function() UIManager:close(dialog); Screen_.gameMenu(plugin, kind, h) end } }
    local title = T(_("%1: how hard?"), Screen_.gameName(kind))
    if h.how == "started" then title = title .. "\n" .. _("The game you have going stays as it is. Your next new game is this hard.") end
    dialog = require("ui/widget/buttondialog"):new{ title = title, title_align = "center", buttons = buttons }
    UIManager:show(dialog)
    return dialog
end

function Screen_.gameMenu(plugin, kind, h)
    local HG = require("gzreader_hubgames")
    local spec = Screen_.HUB_GAMES[kind]
    local online = spec and h.room and HG.available(plugin)
    local dialog
    -- (`more`: where the row goes on a touch screen's sheet, and what it says there: gzreader_gamemenu.lua)
    local function row(text, fn, more)
        local b = { text = text, callback = function() UIManager:close(dialog); if fn then fn() end end }
        for k, v in pairs(more or {}) do b[k] = v end
        return { b }
    end
    local buttons = {}
    if h.continue then buttons[#buttons + 1] = row(_("Continue"), h.continue, { group = "main" }) end
    local Room = online and require(spec.room) or nil
    -- (several games of a kind on the hub at once, and invites: gzreader_gamefriends.lua)
    if online then
        local c = require("gzreader_gamefriends").counts(plugin)
        local waiting = c.waiting + c.invites
        buttons[#buttons + 1] = row(waiting > 0 and T(_("Your online games (%1 waiting on you)"), waiting) or _("Your online games"),
            function() require("gzreader_gamefriends").showGames(plugin, kind) end,
            { group = "hub", label = _("Your online games"), badge = waiting > 0 and T(_("%1 waiting on you"), waiting) or nil })
    end
    if h.pick then buttons[#buttons + 1] = row(h.theme and T(_("Theme: %1…"), h.theme) or _("Theme…"), h.pick, { group = "extra" }) end
    -- (how hard the next new game is: gzreader_gamelevel.lua)
    local Level = require("gzreader_gamelevel")
    if Level.has(kind) then
        buttons[#buttons + 1] = row(T(_("Difficulty: %1…"), Level.name(Level.of(plugin, kind))), function() Screen_.askLevel(plugin, kind, h) end, { group = "extra" })
    end
    -- (a one-player puzzle with friends: the same one for each, fastest wins: gzreader_challenge.lua)
    local Ch = require("gzreader_challenge")
    local hub_on = HG.available(plugin)
    if hub_on and Ch.GAMES[kind] then
        buttons[#buttons + 1] = row(_("Challenge friends…"), function() Ch.ask(plugin, kind, h.after_challenge) end,
            { group = "new", id = "challenge", label = _("Challenge friends"), note = _("The same puzzle, fastest wins") })
        buttons[#buttons + 1] = row(_("Your challenges"), function() require("gzreader_gamefriends").showGames(plugin, "challenge") end, { group = "hub" })
    end
    if hub_on then buttons[#buttons + 1] = row(_("Leaderboard"), function() require("gzreader_leaderboard").show(plugin, kind) end, { group = "hub" }) end
    local guest = online and HG.guest(plugin) or nil
    if online then
        buttons[#buttons + 1] = row(_("New game with friends…"), function() require("gzreader_gamefriends").newGame(plugin, kind, nil, h.room) end,
            { group = "new", id = "friends", label = _("With friends"), note = _("Invite people on your hub") })
        buttons[#buttons + 1] = row(_("Open game (anyone on your hub can join)"), function() Room.choose(plugin, h.room) end,
            { group = "new", id = "open", label = _("Open game"), note = _("Anyone on your hub can join") })
        -- (two devices of one person: hand one to a friend, who plays on the hub as a guest of their own)
        if guest then
            local owner = type(plugin.store.hub) == "table" and plugin.store.hub.owner or nil
            buttons[#buttons + 1] = row(owner and T(_("Play as %1 again"), owner) or _("Stop playing as a guest"), function()
                HG.setGuest(plugin, nil)
                Screen_.gameMenu(plugin, kind, h)
            end, { group = "extra" })
        else
            buttons[#buttons + 1] = row(_("Hand this Kindle to a friend…"), function() Screen_.askGuest(plugin, kind, h) end, { group = "extra" })
        end
    end
    if h.alone then
        buttons[#buttons + 1] = row(Screen_.aloneText(kind), h.alone, { group = "new", id = "alone", label = Screen_.aloneLabel(kind), note = _("Starts now, on this Kindle") })
    end
    buttons[#buttons + 1] = row(_("Cancel"), nil, { group = "cancel" })
    local name = Screen_.gameName(kind)
    local title = name
    if h.theme then title = title .. " · " .. h.theme end
    if guest then title = T(_("%1 · %2 plays as a guest"), title, guest) end
    -- a touch screen: the sheet (the game, how it stands, one main key, tiles); keys: the list
    local okt, touch = pcall(function() return require("gzreader_touch").on() end)
    if okt and touch then
        local standing = {}
        if h.how == "started" then standing[#standing + 1] = _("You have a game going") end
        if h.theme then standing[#standing + 1] = T(_("theme: %1"), h.theme) end
        if guest then standing[#standing + 1] = T(_("%1 plays as a guest"), guest) end
        local oks, sheet = pcall(function()
            return require("gzreader_gamemenu").new{ title = name, standing = #standing > 0 and table.concat(standing, " · ") or nil, buttons = buttons }
        end)
        if oks and sheet then
            dialog = sheet
            UIManager:show(dialog)
            return dialog
        end
        require("gzreader_log").warn("game board: the game's menu as a sheet failed, the list instead:", tostring(sheet))
    end
    if h.how == "started" then title = title .. "\n" .. _("You have a game going.") end
    dialog = require("ui/widget/buttondialog"):new{ title = title, title_align = "center", buttons = buttons }
    UIManager:show(dialog)
    return dialog
end

--- A game's "on your own" tile on the sheet.
function Screen_.aloneLabel(kind)
    if kind == "mancala" or kind == "wordtiles" or kind == "mosaic" then return _("Vs computer") end
    if kind == "bingo" then return _("On my own") end
    return _("New game")
end

--- A game's card pressed on the board (`page`: its continue, newGame, pickTheme and rebuild): its menu.
--- Continue when one's going (or a theme's chosen and nothing begun), Theme… for a word game, New online
--- game on a device joined to a hub, a new game on your own, Cancel.
function Screen_.cardMenu(plugin, kind, page)
    local how, theme = Screen_.standing(plugin, kind)
    local spec = Screen_.HUB_GAMES[kind]
    return Screen_.gameMenu(plugin, kind, {
        how = how, theme = theme,
        continue = (how == "started" or how == "chosen") and function() page:continue(kind) end or nil,
        pick = Board().WORD_GAMES[kind] and function() page:pickTheme(kind) end or nil,
        alone = function() page:newGame(kind, true) end,
        room = spec and function(room)
            require(spec.screen).show(plugin, { room = room, on_close = function() if not page.closed then page:rebuild() end end })
        end or nil,
    })
end

--- A game that can be played with people, from inside it: on your own (on_alone()), or with people on the hub
--- (on_room(room)): the same menu, without Continue (you're in it).
function Screen_.askHub(plugin, kind, on_alone, on_room)
    return Screen_.gameMenu(plugin, kind, { alone = on_alone, room = on_room })
end

--- Hand this device to a friend: their name, then the same menu again (games on the hub as a guest).
function Screen_.askGuest(plugin, kind, h)
    local InputDialog = require("ui/widget/inputdialog")
    local HG = require("gzreader_hubgames")
    local input
    input = InputDialog:new{
        title = _("Hand this Kindle to a friend"),
        description = _("Your friend plays games on your hub as a guest, under their own name: so you can play them from your other device. Their wins don't go in your history. Play as yourself again from any game's menu."),
        input = "",
        input_hint = _("Your friend's name"),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(input) end },
            { text = _("Hand it over"), is_enter_default = true, callback = function()
                local name = HG.cleanGuest(input:getInputText())
                if not name then return end
                UIManager:close(input)
                HG.setGuest(plugin, name)
                Screen_.gameMenu(plugin, kind, h)
            end },
        } },
    }
    UIManager:show(input)
    input:onShowKeyboard()
    return input
end

--- New game in a game played on your own: on a device joined to a hub the same menu as from the board (on
--- your own, or with people on the hub). `page`: the open game, closed when a game on the hub is chosen (its
--- screen opens instead, closing back to what the game's would have); `alone()`: a new game on your own.
function Screen_.newGameAsk(plugin, kind, page, alone)
    local spec = Screen_.HUB_GAMES[kind]
    if not (spec and require("gzreader_hubgames").available(plugin)) then return alone() end
    return Screen_.askHub(plugin, kind, alone, function(room)
        local on_close = page.on_close
        page.on_close = nil
        UIManager:close(page, "full")
        require(spec.screen).show(plugin, { room = room, on_close = on_close })
    end)
end

---------------------------------------------------------------- the board

local Page

--- A trophy cup in a box `w` × `h`: dark when won, an outline when not.
function Screen_.trophy(bb, x, y, w, h, won)
    local GC = require("gzreader_gamecolour")
    -- (a cup won is gold on a colour screen)
    local ink = won and Blitbuffer.COLOR_BLACK or Blitbuffer.gray(0.45)
    local cw = math.floor(w * 0.56)
    local cx = x + math.floor((w - cw) / 2)
    local bowl_h = math.floor(h * 0.46)
    local function bar(yy, ww, hh)
        if won then GC.rect(bb, x + math.floor((w - ww) / 2), yy, ww, hh, GC.GOLD, Blitbuffer.COLOR_BLACK)
        else bb:paintRect(x + math.floor((w - ww) / 2), yy, ww, hh, ink) end
    end
    if won then
        for k = 0, bowl_h - 1 do
            local ww = math.floor(cw * (1 - 0.45 * (k / bowl_h) ^ 2))
            bar(y + k, ww, 1)
        end
    else
        bb:paintBorder(cx, y, cw, bowl_h, math.max(1, math.floor(w / 24)), ink, math.floor(cw / 3))
    end
    -- handles
    local hw = math.max(2, math.floor(w * 0.14))
    GC.border(bb, cx - hw, y + math.floor(bowl_h * 0.12), hw + 1, math.floor(bowl_h * 0.5), math.max(1, math.floor(w / 28)), won and GC.GOLD or nil, ink)
    GC.border(bb, cx + cw - 1, y + math.floor(bowl_h * 0.12), hw + 1, math.floor(bowl_h * 0.5), math.max(1, math.floor(w / 28)), won and GC.GOLD or nil, ink)
    -- stem and base
    bar(y + bowl_h, math.max(2, math.floor(w * 0.1)), math.floor(h * 0.24))
    bar(y + bowl_h + math.floor(h * 0.24), math.floor(w * 0.42), math.max(2, math.floor(h * 0.08)))
    bar(y + bowl_h + math.floor(h * 0.32), math.floor(w * 0.6), math.max(2, math.floor(h * 0.12)))
end

--- The achievements panel's three parts across a width `w`: { trophies,
--- streak, latest = { x (from the panel's left), w } }. Pure.
function Screen_.panelParts(w)
    local tw = math.floor(w * 0.42)
    local sw = math.floor(w * 0.27)
    return { trophies = { x = 0, w = tw }, streak = { x = tw, w = sw }, latest = { x = tw + sw, w = w - tw - sw } }
end

--- The trophies won, the newest first: a list of the achievements' entries.
function Screen_.wonNewestFirst(list)
    local won = {}
    for _i, t in ipairs(list) do if t.at then won[#won + 1] = t end end
    table.sort(won, function(a, b) return a.at > b.at end)
    return won
end

local function pageClass()
    if Page then return Page end
    local GestureRange = require("ui/gesturerange")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local TextWidget = require("ui/widget/textwidget")
    local Screen = Device.screen
    local S = function(n) return Screen:scaleBySize(n) end

    Page = InputContainer:extend{ covers_fullscreen = true, name = "game board" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys() and Device:hasDPad() and not self.touch
        self.focus = 1
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                GbClose = { { g.Back } },
                GbHome = { { "Home" } },
                GbUp = { { "Up" }, event = "GbMove", args = "n" },
                GbDown = { { "Down" }, event = "GbMove", args = "s" },
                GbLeft = { { "Left" }, event = "GbMove", args = "w" },
                GbRight = { { "Right" }, event = "GbMove", args = "e" },
                GbPress = { { "Press" } },
            }
            self.key_events.GbNextPage = { { g.PgFwd }, event = "GbTurn", args = 1 }
            self.key_events.GbLastPage = { { g.PgBack }, event = "GbTurn", args = -1 }
            if Device:hasKeyboard() then self.key_events.GbPanel = { { "Menu" } } end
        end
        if self.touch then
            self.ges_events = {
                GbTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
                GbSwipe = { GestureRange:new{ ges = "swipe", range = function() return self.dimen end } },
            }
        end
        self.widgets = {}
        self:build()
    end

    function Page:freeWidgets()
        for _i, w in ipairs(self.widgets) do if w.free then w:free() end end
        self.widgets = {}
    end

    function Page:text(str, f, max_w)
        local w = TextWidget:new{ text = str, face = f, max_width = max_w }
        self.widgets[#self.widgets + 1] = w
        return w
    end

    --- A font size whose letters are about `px` pixels tall.
    local function sizeFor(px) return math.max(5, math.floor(px * 160 / Screen:getDPI() + 0.5)) end

    --- Lay it out as a game table (everything drawn in paintTo):
    --- - the board's frame, its name and the date on a banner, a round close token;
    --- - TODAY'S PAPER: three playing cards (no sudoku), each a picture of its puzzle;
    --- - the theme's box lid (tap: choose a theme) and a die (New puzzles), then its four cards;
    --- - the trophy cabinet (every achievement, the ones won dark) and the score card.
    --- self.items: what a tap or Press runs, { x, y, w, h, row, run, … }.
    function Page:build()
        self:freeWidgets()
        local B = Board()
        local plugin = self.plugin
        local W, H = self.dimen.w, self.dimen.h
        local frame = S(10)
        local margin = frame + S(10)
        local room = W - margin * 2
        self.frame = frame
        self.items = {}
        -- the banner
        local white = Blitbuffer.COLOR_WHITE
        local title = TextWidget:new{ text = _("GAME BOARD"), face = face("NotoSerif-Bold.ttf", 16, "smallinfofontbold"), fgcolor = white }
        self.widgets[#self.widgets + 1] = title
        local close_d = self.touch and math.max(S(34), title:getSize().h + S(8)) or 0
        local date = TextWidget:new{ text = require("gzreader_dailyscreen").dateText(os.time()), face = face("NotoSerif-Italic.ttf", 9, "smallinfofont"),
            max_width = room - title:getSize().w - close_d - S(40), fgcolor = white }
        self.widgets[#self.widgets + 1] = date
        local banner_h = title:getSize().h + S(12)
        self.banner = { title = title, date = date, x = margin, y = frame + S(8), w = room - close_d - S(10), h = banner_h }
        self.close = self.touch and { x = W - margin - close_d, y = frame + S(8) + math.floor((banner_h - close_d) / 2), d = close_d } or nil
        local y = self.banner.y + banner_h + S(10)
        local label_face = face("NotoSerif-Bold.ttf", 10, "smallinfofontbold")
        local card_face = Font:getFace("smallinfofontbold", 14)
        local note_face = Font:getFace("smallinfofont", 12)
        local keys_hint = (not self.touch) and self:text(_("5-way: move · Press: open · Page keys: more games · Back: close"), Font:getFace("smallinfofont", 12), room) or nil
        local bottom = H - frame - S(8) - (keys_hint and keys_hint:getSize().h + S(6) or 0)
        self.hint = keys_hint and { widget = keys_hint, y = bottom + S(4) } or nil
        -- how tall each part can be
        local gap = S(10)
        local cols = Screen_.COLUMNS
        local cw = math.floor((room - gap * (cols - 1)) / cols)
        local label_h = self:text("Ag", label_face):getSize().h + S(10)
        local fixed = label_h * 2 + gap * 4
        local avail = bottom - y - fixed
        local shown, page_no = Screen_.onPage(Screen_.page_no)
        Screen_.page_no = page_no
        local pages = Screen_.pages()
        local rows = Screen_.ROWS
        -- (the achievements under the games: a panel about a quarter of the room, a strip for friends on a hub)
        local okh, HGm = pcall(require, "gzreader_hubgames")
        local on_hub = okh and HGm.available(plugin)
        local strip_h = on_hub and (S(40) + gap) or 0
        local panel_min = math.max(S(130), math.floor(avail * 0.24))
        local ch = math.floor(math.min(cw * 1.05, (avail - panel_min - strip_h - gap * (rows - 1)) / rows))
        self.labels, self.cards = {}, {}
        local function label(str, right)
            local l = self:text(str, label_face, room)
            local r = right and self:text(right, note_face, room - l:getSize().w - S(20)) or nil
            self.labels[#self.labels + 1] = { widget = l, right = r, y = y }
            y = y + label_h
        end
        -- the games: this page's three rows of four, each card with what it's on and how far
        local going = Screen_.inPlay(plugin)
        local going_said = going == 1 and _("1 going") or T(_("%1 going"), going)
        -- (more than one page: its number, and an arrow each way at the label's right end)
        self.pager = nil
        if pages > 1 then
            going_said = going_said .. " \u{00B7} " .. T(_("page %1 of %2"), page_no, pages)
            local d = label_h - S(4)
            self.pager = { y = y - S(2), d = d, prev = { x = margin + room - d * 2 - S(10) }, next = { x = margin + room - d }, page = page_no, pages = pages }
        end
        label(_("GAMES"), going_said)
        if self.pager then self.labels[#self.labels].right_inset = self.pager.d * 2 + S(20) end
        for i, kind in ipairs(shown) do
            local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
            local how, theme = Screen_.standing(plugin, kind)
            local c = { kind = kind, how = how, done = how == "done", began = how == "started", row = row + 1,
                x = margin + col * (cw + gap), y = y + row * (ch + gap), w = cw, h = ch, run = function() return self:play(kind) end }
            c.name = self:text(Screen_.gameName(kind), card_face, cw - S(12))
            local note = Screen_.cardNote(how, theme)
            if not note and B.WORD_GAMES[kind] then note = _("Choose a theme") end -- (short: it must fit a narrow card at a size that reads)
            c.note = note and self:text(note, note_face, cw - S(12)) or nil
            self.cards[#self.cards + 1] = c
            self.items[#self.items + 1] = c
        end
        y = y + (ch + gap) * rows
        -- achievements: the trophies won, the days running and the latest finishes, in one panel
        -- (the owner, 2026-12-03: the trophy cabinet and the score card were mostly empty room)
        local list, an = B.achievements(plugin)
        local stats = B.store(plugin).stats
        local run_days = B.streak(stats.days, os.date("%Y-%m-%d"))
        label(_("ACHIEVEMENTS"), T(_("%1 of %2 won"), an, #list))
        local function open(side) return function()
            require("gzreader_trophyscreen").show(plugin, side, function() self:rebuild() end)
            return true
        end end
        local head_face = face("NotoSerif-Bold.ttf", 11, "smallinfofontbold")
        local ph = math.max(S(100), bottom - y - strip_h)
        local ach = { x = margin, y = y, w = room, h = ph, parts = Screen_.panelParts(room) }
        local pt, ps, pr = ach.parts.trophies, ach.parts.streak, ach.parts.latest
        -- the trophies: the cups won (the newest first), the next one and how far
        local tro = { row = rows + 1, x = margin + pt.x, y = y, w = pt.w, h = ph, run = open("trophies") }
        tro.title = self:text(_("Trophies"), head_face, pt.w - S(70))
        tro.count = self:text(T(_("%1 of %2"), an, #list), note_face, S(70))
        tro.won = Screen_.wonNewestFirst(list)
        local nu = B.nextUp(plugin)
        tro.next = self:text(nu and T(_("Next up: %1"), nu.a.title) or (an == #list and _("Every trophy won!") or _("Next up: finish a puzzle")), card_face, pt.w - S(20))
        tro.next_frac = nu and nu.have / nu.need or nil
        tro.next_note = nu and self:text(T(_("%1 of %2"), nu.have, nu.need), note_face, pt.w - S(20)) or nil
        -- the days running, big, and this week as a square a day (Monday first)
        local streak = { row = rows + 1, x = margin + ps.x, y = y, w = ps.w + pr.w, h = ph, run = open("scores") }
        streak.title = self:text(_("This week"), head_face, ps.w - S(20))
        streak.big = self:text(tostring(run_days), Font:getFace("smallinfofontbold", 18))
        streak.sum = self:text(run_days == 1 and _("day running") or _("days running"), note_face, ps.w - S(30) - streak.big:getSize().w)
        streak.total = self:text(T(_("%1 finished"), stats.total or 0), note_face, ps.w - S(20))
        streak.week = {}
        local tm = os.date("*t")
        local wd = (tm.wday + 5) % 7
        local days = stats.days or {}
        local letters = { _("M"), _("T"), _("W"), _("T"), _("F"), _("S"), _("S") }
        for i = 0, 6 do
            local t = os.time({ year = tm.year, month = tm.month, day = tm.day - wd + i, hour = 12 })
            streak.week[i + 1] = { n = days[os.date("%Y-%m-%d", t)], future = i > wd, letter = self:text(letters[i + 1], note_face) }
        end
        -- the latest finishes (as many as fit, when painted)
        streak.latest_title = self:text(_("Latest"), head_face, pr.w - S(20))
        streak.lines = {}
        local history = B.store(plugin).history
        local line_face = Font:getFace("smallinfofont", 11)
        for i = 1, math.min(#history, 8) do
            local h = history[i]
            streak.lines[i] = {
                day = self:text(require("gzreader_trophyscreen").dayText(h.t), line_face, pr.w - S(20)),
                what = self:text(B.kindName(h.k) .. (h.s and (" · " .. h.s) or ""), line_face, pr.w - S(20)),
            }
        end
        if #streak.lines == 0 then streak.none = self:text(_("Nothing finished yet."), note_face, pr.w - S(20)) end
        ach.tro, ach.streak = tro, streak
        -- Friends, a strip under the panel, on a device joined to a hub (gzreader_gamefriends.lua)
        local friends
        self.leader = nil
        if on_hub then
            local c = require("gzreader_gamefriends").counts(plugin)
            -- (the strip's right end: the hub's leaderboard: gzreader_leaderboard.lua)
            local lb_w = math.max(S(150), math.floor(room * 0.3))
            local lb = { row = rows + 2, x = margin + room - lb_w, y = y + ph + gap, w = lb_w, h = strip_h - gap,
                run = function() require("gzreader_leaderboard").show(plugin, nil, function() if not self.closed then self:rebuild() end end); return true end }
            lb.label = self:text(_("Leaderboard") .. " \u{203A}", face("NotoSerif-Bold.ttf", 11, "smallinfofontbold"), lb_w - S(20))
            self.leader = lb
            friends = { row = rows + 2, x = margin, y = y + ph + gap, w = room - lb_w - gap, h = strip_h - gap, waiting = c.waiting, invites = c.invites,
                run = function() require("gzreader_gamefriends").show(plugin, function() self:rebuild() end); return true end }
            friends.title = self:text(_("Friends"), head_face, S(120))
            local said = (c.waiting == 1 and _("1 game waiting on you") or T(_("%1 games waiting on you"), c.waiting))
                .. " · " .. (c.invites > 0 and (c.invites == 1 and _("1 invite to you") or T(_("%1 invites to you"), c.invites)) or _("Invite someone on your hub"))
            friends.note = self:text(said, (c.waiting > 0 or c.invites > 0) and card_face or note_face, friends.w - friends.title:getSize().w - S(40))
        end
        self.ach, self.friends = ach, friends
        self.items[#self.items + 1] = tro
        self.items[#self.items + 1] = streak
        if friends then self.items[#self.items + 1] = friends end
        if friends and self.leader then self.items[#self.items + 1] = self.leader end
        if self.focus > #self.items then self.focus = #self.items end
    end

    ---------------------------------------------------------------- drawing

    local function shade(v) return Blitbuffer.gray(v) end

    --- A card's shadow, then the card.
    local function cardBox(bb, x, y, w, h, r, fill)
        local off = math.max(2, S(3))
        bb:paintRoundedRect(x + off, y + off, w, h, shade(0.55), r)
        bb:paintRoundedRect(x, y, w, h, fill or Blitbuffer.COLOR_WHITE, r)
        bb:paintBorder(x, y, w, h, math.max(1, S(1)), Blitbuffer.COLOR_BLACK, r)
    end

    function Page:glyph(ch, px)
        self.glyphs = self.glyphs or {}
        local key = ch .. ":" .. px
        if not self.glyphs[key] then
            self.glyphs[key] = TextWidget:new{ text = ch, face = Font:getFace("smallinfofontbold", sizeFor(px)) }
            self.widgets[#self.widgets + 1] = self.glyphs[key]
        end
        return self.glyphs[key]
    end

    local function centred(bb, w, x, y, cw, chh)
        local sz = w:getSize()
        w:paintTo(bb, x + math.floor((cw - sz.w) / 2), y + math.floor(((chh or cw) - sz.h) / 2))
    end

    --- The picture on a card: a little puzzle of its kind in a square of side `d`.
    function Page:picture(bb, kind, x, y, d)
        local black = Blitbuffer.COLOR_BLACK
        local thin = math.max(1, math.floor(d / 120))
        if kind == "words" then
            local rows = { "GAMEBO", "RTWORD", "AXPUZL", "SEARCH", "ZLEFUN", "MQBOOK" }
            local c = math.floor(d / 6)
            for r, line in ipairs(rows) do
                for k = 1, 6 do
                    if c >= S(7) then centred(bb, self:glyph(line:sub(k, k), math.floor(c * 0.55)), x + (k - 1) * c, y + (r - 1) * c, c)
                    else bb:paintRect(x + (k - 1) * c + math.floor(c / 3), y + (r - 1) * c + math.floor(c / 3), 2, 2, shade(0.6)) end
                end
            end
            -- a word found: ringed
            bb:paintBorder(x + 1, y + 3 * c + math.floor(c * 0.1), c * 6 - 2, math.floor(c * 0.8), math.max(1, thin * 2), black, math.floor(c * 0.4))
            bb:paintBorder(x + 3 * c + math.floor(c * 0.1), y + 1, math.floor(c * 0.8), c * 3 - 2, math.max(1, thin * 2), black, math.floor(c * 0.4))
        elseif kind == "cross" then
            local n = 7
            local c = math.floor(d / n)
            local blacks = { [1] = true, [3] = true, [5] = true, [15] = true, [17] = true, [19] = true, [29] = true, [31] = true, [33] = true,
                [43] = true, [45] = true, [47] = true, [8] = true, [12] = true, [36] = true, [40] = true }
            for i = 0, n * n - 1 do
                local cx, cy = x + (i % n) * c, y + math.floor(i / n) * c
                if blacks[i] then bb:paintRect(cx, cy, c, c, black)
                else bb:paintBorder(cx, cy, c + thin, c + thin, thin, black) end
            end
            local word = "BOOK"
            for k = 1, 4 do
                if c >= S(8) then centred(bb, self:glyph(word:sub(k, k), math.floor(c * 0.55)), x + k * c, y + 3 * c, c) end
            end
            if c >= S(8) then
                for _i, at in ipairs({ 0, 2, 4, 6, 14, 28 }) do
                    bb:paintRect(x + (at % n) * c + thin * 2, y + math.floor(at / n) * c + thin * 2, math.max(2, math.floor(c / 6)), math.max(2, math.floor(c / 6)), shade(0.6))
                end
            end
        elseif kind == "sudoku" then
            -- a corner of the grid: three boxes by three, heavy lines between them, a few numbers in
            local n = 6
            local c = math.floor(d / n)
            for i = 0, n do
                local t = (i % 3 == 0) and math.max(2, thin * 2) or thin
                bb:paintRect(x + i * c, y, t, c * n + t, i % 3 == 0 and black or shade(0.5))
                bb:paintRect(x, y + i * c, c * n + t, t, i % 3 == 0 and black or shade(0.5))
            end
            for _i, at in ipairs({ { 0, 0, "5" }, { 2, 1, "3" }, { 4, 0, "7" }, { 1, 3, "9" }, { 3, 2, "1" }, { 5, 4, "4" }, { 0, 5, "2" }, { 3, 5, "8" } }) do
                if c >= S(8) then centred(bb, self:glyph(at[3], math.floor(c * 0.6)), x + at[1] * c + thin, y + at[2] * c + thin, c) end
            end
        elseif kind == "maze" then
            local n = 7
            local m = Pz().maze("game board picture", n, n)
            local c = math.floor(d / n)
            local t = math.max(2, thin * 2)
            for i = 1, n * n do
                local open = m.cells[i] or 0
                local cx, cy = x + ((i - 1) % n) * c, y + math.floor((i - 1) / n) * c
                if open % 2 == 0 then bb:paintRect(cx, cy, c + t, t, black) end                          -- north
                if math.floor(open / 8) % 2 == 0 then bb:paintRect(cx, cy, t, c + t, black) end          -- west
                if i > n * (n - 1) and math.floor(open / 4) % 2 == 0 then bb:paintRect(cx, cy + c, c + t, t, black) end
                if i % n == 0 and math.floor(open / 2) % 2 == 0 then bb:paintRect(cx + c, cy, t, c + t, black) end
            end
            fillDisc(bb, x + math.floor(c / 2), y + math.floor(c / 2), math.max(2, math.floor(c / 4)), black)
            bb:paintRect(x + (n - 1) * c + math.floor(c / 3), y + (n - 1) * c + math.floor(c / 3), math.max(2, math.floor(c / 3)), math.max(2, math.floor(c / 3)), shade(0.4))
        elseif kind == "bingo" then
            -- a little card: five by five, a line of counters across it, a ball beside
            local n = 5
            local c = math.floor(d * 0.78 / n)
            local gx, gy = x, y + math.floor((d - c * n) / 2)
            for i = 0, n do
                bb:paintRect(gx + i * c, gy, thin, c * n + thin, black)
                bb:paintRect(gx, gy + i * c, c * n + thin, thin, black)
            end
            local dots = { { 0, 0 }, { 1, 1 }, { 2, 2 }, { 3, 3 }, { 4, 4 }, { 3, 0 }, { 0, 3 }, { 4, 1 } }
            for _i, p in ipairs(dots) do
                local GC = require("gzreader_gamecolour")
                GC.circle(bb, gx + p[1] * c + math.floor(c / 2), gy + p[2] * c + math.floor(c / 2), math.max(2, math.floor(c * 0.34)), GC.RED, black)
            end
            local r = math.floor(d * 0.12)
            fillDisc(bb, x + d - r, y + r + math.floor(d * 0.06), r, black)
            fillDisc(bb, x + d - r, y + r + math.floor(d * 0.06), math.floor(r * 0.6), Blitbuffer.COLOR_WHITE)
        elseif kind == "mosaic" then
            -- a corner of a wall: three by three tiles, some laid, some still to come
            local n = 3
            local c = math.floor(d / n)
            local tile = require("gzreader_mosaicscreen").drawTile
            local laid = { [1] = true, [2] = true, [4] = true, [5] = true, [9] = true }
            for i = 0, n * n - 1 do
                local row, col = math.floor(i / n), i % n
                local cx, cy = x + col * c, y + row * c
                bb:paintRect(cx, cy, c, c, shade(0.08))
                bb:paintBorder(cx, cy, c + thin, c + thin, thin, shade(0.5))
                tile(bb, cx, cy, c, ((col - row) % 5) + 1, not laid[i + 1])
            end
            bb:paintBorder(x, y, c * n + thin, c * n + thin, math.max(2, thin * 2), black)
        elseif kind == "mahjong" then
            -- three tiles stacked: a dot, a bamboo and a dragon, the top one a step up and left
            local MS = require("gzreader_mahjongscreen")
            local tw = math.floor(d * 0.36)
            local th = math.floor(tw * 4 / 3)
            local dp = math.max(2, math.floor(tw * 0.12))
            local spots = { { 0.1, 0.42, { s = "dots", n = 5 } }, { 0.5, 0.42, { s = "bamboo", n = 3 } }, { 0.3 - 0.04, 0.12, { s = "dragon", n = 1 } } }
            for _i, sp in ipairs(spots) do
                local tx, ty = x + math.floor(d * sp[1]), y + math.floor(d * sp[2])
                local r = math.max(2, math.floor(tw / 8))
                bb:paintRoundedRect(tx + dp, ty + dp, tw, th, shade(0.6), r)
                bb:paintRoundedRect(tx, ty, tw, th, Blitbuffer.COLOR_WHITE, r)
                bb:paintBorder(tx, ty, tw, th, math.max(1, thin), black, r)
                MS.drawFace(bb, tx, ty, tw, th, sp[3], function(str, px, bold)
                    local f = bold and Font:getFace("smallinfofontbold", sizeFor(px)) or face("NotoSansCJKsc-Regular.otf", sizeFor(px), "cfont")
                    local t = TextWidget:new{ text = str, face = f }
                    self.widgets[#self.widgets + 1] = t
                    return t
                end)
            end
        elseif kind == "hangman" then
            -- the gallows with half a figure, and a word begun under it
            local gh = math.floor(d * 0.74)
            require("gzreader_hangmanscreen").drawGallows(bb, x + math.floor(d * 0.12), y, gh, gh, 4)
            local n = 5
            local c = math.floor(d / n)
            for i = 0, n - 1 do
                bb:paintRect(x + i * c + math.floor(c * 0.15), y + d - math.max(2, thin * 2), c - math.floor(c * 0.3), math.max(2, thin * 2), black)
            end
        elseif kind == "wordguess" then
            -- two guesses: the letters marked, the second all in place
            local WS = require("gzreader_wordguessscreen")
            local c = math.floor(d / 3)
            local rows = { { "A", ".", "R", "y", "T", "g" }, { "T", "g", "O", "g", "T", "g" } }
            for r, row in ipairs(rows) do
                for i = 1, 3 do
                    WS.drawLetter(bb, x + (i - 1) * c, y + math.floor(d * 0.14) + (r - 1) * c, c, row[i * 2 - 1], row[i * 2], function(str, px, colour)
                        local t = TextWidget:new{ text = str, face = Font:getFace("smallinfofontbold", sizeFor(px)), fgcolor = colour }
                        self.widgets[#self.widgets + 1] = t
                        return t
                    end)
                end
            end
        elseif kind == "groups" then
            -- a group found (a dark band) over two rows of cards, one chosen
            local c = math.floor(d / 4)
            local gapc = math.max(1, math.floor(c * 0.12))
            local rh = math.floor((d - gapc * 2) / 3)
            bb:paintRoundedRect(x, y, c * 4 - gapc, rh, shade(0.75), math.floor(rh / 5))
            require("gzreader_gamecolour").rounded(bb, x, y, c * 4 - gapc, rh, require("gzreader_gamecolour").GOLD, nil, math.floor(rh / 5))
            for r = 1, 2 do
                for i = 0, 3 do
                    local cx, cy = x + i * c, y + r * (rh + gapc)
                    local picked = (r == 1 and i == 1) or (r == 2 and i == 2)
                    bb:paintRoundedRect(cx, cy, c - gapc, rh, picked and black or Blitbuffer.COLOR_WHITE, math.floor(rh / 5))
                    bb:paintBorder(cx, cy, c - gapc, rh, math.max(1, thin), black, math.floor(rh / 5))
                    bb:paintRect(cx + math.floor(c * 0.2), cy + math.floor(rh / 2) - thin, math.floor(c * 0.45), math.max(2, thin * 2), picked and Blitbuffer.COLOR_WHITE or shade(0.5))
                end
            end
        elseif kind == "hive" then
            -- the honeycomb: seven cells, the middle one dark (gold in colour)
            local HS = require("gzreader_hivescreen")
            local GC = require("gzreader_gamecolour")
            local r = math.floor(d / 5.4)
            local cx, cy = x + math.floor(d / 2), y + math.floor(d / 2)
            local dx, dy = math.floor(r * 1.6), math.floor(r * 1.85)
            for i, p in ipairs({ { 0, 0 }, { 0, -dy }, { dx, -math.floor(dy / 2) }, { dx, math.floor(dy / 2) }, { 0, dy }, { -dx, math.floor(dy / 2) }, { -dx, -math.floor(dy / 2) } }) do
                HS.cell(bb, cx + p[1], cy + p[2], r, nil, black)
                if i == 1 then HS.cell(bb, cx + p[1], cy + p[2], r - math.max(1, thin), GC.GOLD, black)
                else HS.cell(bb, cx + p[1], cy + p[2], r - math.max(1, thin), GC.PALE, Blitbuffer.COLOR_WHITE) end
            end
        elseif kind == "square" then
            -- the square, a dot for each letter, and a word's line across it
            local LQ = require("gzreader_lettersquarescreen")
            local GC = require("gzreader_gamecolour")
            local pad = math.floor(d * 0.14)
            local s2 = d - pad * 2
            local sx, sy = x + pad, y + pad
            bb:paintRect(sx, sy, s2, s2, Blitbuffer.COLOR_WHITE)
            GC.rect(bb, sx, sy, s2, s2, GC.PALE, nil)
            bb:paintBorder(sx, sy, s2, s2, math.max(1, thin * 2), black)
            local function spot(side, at)
                local along = math.floor(s2 * at / 4)
                if side == 1 then return sx + along, sy elseif side == 2 then return sx + s2, sy + along
                elseif side == 3 then return sx + along, sy + s2 end
                return sx, sy + along
            end
            local path = { { 1, 1 }, { 3, 2 }, { 2, 1 }, { 4, 3 }, { 1, 3 } }
            for i = 2, #path do
                local ax, ay = spot(path[i - 1][1], path[i - 1][2])
                local bx, by2 = spot(path[i][1], path[i][2])
                LQ.line(bb, ax, ay, bx, by2, math.max(2, thin * 3), GC.BLUE, black)
            end
            local dot = math.max(2, math.floor(d * 0.045))
            for side = 1, 4 do
                for at = 1, 3 do
                    local px, py = spot(side, at)
                    GC.disc(bb, px, py, dot + math.max(1, thin), black)
                    local on_path = false
                    for _i, p in ipairs(path) do if p[1] == side and p[2] == at then on_path = true end end
                    if not on_path then GC.disc(bb, px, py, dot - math.max(0, thin - 1), Blitbuffer.COLOR_WHITE) end
                end
            end
        elseif kind == "pattern" then
            -- four tiles: two that share a frame, one bare
            local PS = require("gzreader_patterntilesscreen")
            local c = math.floor(d / 2)
            for i, cell in ipairs({ "aba", "cbd", "---", "fee" }) do
                PS.tile(bb, x + ((i - 1) % 2) * c, y + math.floor((i - 1) / 2) * c, c, cell)
            end
        elseif kind == "triangles" then
            -- a sailboat half made: two triangles filled, the dots and a line still to draw
            local TS = require("gzreader_trianglesscreen")
            local TR = require("gzreader_triangles")
            local LQ = require("gzreader_lettersquarescreen")
            local GC = require("gzreader_gamecolour")
            local B = TR.build(TR.picture("boat"))
            local u = d / TR.GRID
            local function at(i) return x + math.floor(B.dots[i].x * u), y + math.floor(B.dots[i].y * u) end
            for i, t in ipairs(B.tris) do
                if i == 2 or i == 4 then
                    local col = TR.COLOURS[t.colour]
                    local ax, ay = at(t.a)
                    local bx, by2 = at(t.b)
                    local cx, cy = at(t.c)
                    TS.triangle(bb, ax, ay, bx, by2, cx, cy, col[1], col[2])
                end
            end
            for i, l in ipairs(B.lines) do
                if i ~= 1 and i ~= 6 then
                    local ax, ay = at(l.a)
                    local bx, by2 = at(l.b)
                    LQ.line(bb, ax, ay, bx, by2, math.max(1, thin * 2), nil, black)
                end
            end
            local dot = math.max(2, math.floor(d * 0.05))
            for i = 1, #B.dots do
                local px, py = at(i)
                GC.disc(bb, px, py, dot + math.max(1, thin), black)
                GC.disc(bb, px, py, dot - math.max(0, thin - 1), Blitbuffer.COLOR_WHITE)
            end
        elseif kind == "battleship" then
            -- a corner of the sea: a ship with one square hit, and a miss beside it
            local GC = require("gzreader_gamecolour")
            local n = 5
            local c = math.floor(d / n)
            GC.rect(bb, x, y, c * n, c * n, "#d0ebff", nil)
            for i = 0, n do
                bb:paintRect(x + i * c, y, thin, c * n + thin, i % n == 0 and black or shade(0.45))
                bb:paintRect(x, y + i * c, c * n + thin, thin, i % n == 0 and black or shade(0.45))
            end
            for i = 1, 3 do bb:paintRect(x + i * c + thin, y + 2 * c + thin, c - thin, c - thin, shade(0.35)) end
            GC.rect(bb, x + 2 * c + thin, y + 2 * c + thin, c - thin, c - thin, GC.RED, nil)
            local arm = math.floor(c * 0.28)
            for k = -arm, arm do
                bb:paintRect(x + 2 * c + math.floor(c / 2) + k - 1, y + 2 * c + math.floor(c / 2) + k - 1, 3, 3, black)
                bb:paintRect(x + 2 * c + math.floor(c / 2) + k - 1, y + 2 * c + math.floor(c / 2) - k - 1, 3, 3, black)
            end
            for _i, at in ipairs({ { 0, 0 }, { 3, 1 }, { 1, 4 } }) do
                GC.circle(bb, x + at[1] * c + math.floor(c / 2), y + at[2] * c + math.floor(c / 2), math.max(2, math.floor(c * 0.2)), GC.BLUE, black, math.max(2, thin))
            end
        elseif kind == "mancala" then
            -- a little board: two rows of pits between two stores, a few stones
            local GC = require("gzreader_gamecolour")
            local bh = math.floor(d * 0.5)
            local by = y + math.floor((d - bh) / 2)
            bb:paintRoundedRect(x, by, d, bh, shade(0.14), math.floor(bh / 5))
            GC.rounded(bb, x, by, d, bh, "#e6c79c", nil, math.floor(bh / 5))
            bb:paintBorder(x, by, d, bh, math.max(2, thin * 2), black, math.floor(bh / 5))
            local sw = math.floor(d * 0.13)
            local pad = math.max(2, math.floor(d * 0.03))
            for _i, sx in ipairs({ x + pad, x + d - pad - sw }) do
                bb:paintRoundedRect(sx, by + pad, sw, bh - pad * 2, Blitbuffer.COLOR_WHITE, math.floor(sw / 3))
                bb:paintBorder(sx, by + pad, sw, bh - pad * 2, thin, black, math.floor(sw / 3))
            end
            local pc = math.floor((d - sw * 2 - pad * 4) / 4)
            local pr = math.floor(math.min(pc, (bh - pad * 3) / 2) / 2) - 1
            for row = 0, 1 do
                for col = 0, 3 do
                    local cx = x + pad * 2 + sw + col * pc + math.floor(pc / 2)
                    local cy = by + math.floor(bh * (row == 0 and 0.28 or 0.72))
                    fillDisc(bb, cx, cy, pr, black)
                    fillDisc(bb, cx, cy, pr - math.max(1, thin), Blitbuffer.COLOR_WHITE)
                    if (row + col) % 3 ~= 1 then GC.circle(bb, cx, cy, math.max(1, math.floor(pr * 0.45)), GC.TILES[(row * 4 + col) % 5 + 1], black) end
                end
            end
        elseif kind == "wordtiles" then
            -- a corner of the board: a word across and one down, on bonus squares
            local n = 5
            local c = math.floor(d / n)
            local GC = require("gzreader_gamecolour")
            -- (WORD across, TOY down through its O)
            local tiles = { [6] = "W", [7] = "O", [8] = "R", [9] = "D", [2] = "T", [12] = "Y" }
            local bonus = { [1] = "TW", [19] = "DL", [13] = "DW", [23] = "TL" }
            local spec = require("gzreader_wordtilesscreen").BONUS
            for i = 1, n * n do
                local row, col = math.floor((i - 1) / n), (i - 1) % n
                local cx, cy = x + col * c, y + row * c
                if tiles[i] then
                    require("gzreader_wordtilesscreen").drawTile(bb, cx, cy, c, tiles[i], nil, function(str, f, colour)
                        local t = require("ui/widget/textwidget"):new{ text = str, face = f, fgcolor = colour }
                        self.widgets[#self.widgets + 1] = t
                        return t
                    end)
                else
                    local b = bonus[i] and spec[bonus[i]]
                    bb:paintRect(cx, cy, c, c, b and shade(b.grey) or Blitbuffer.COLOR_WHITE)
                    if b then GC.rect(bb, cx, cy, c, c, b.hex, nil) end
                    bb:paintBorder(cx, cy, c + thin, c + thin, thin, shade(0.5))
                end
            end
            bb:paintBorder(x, y, c * n + thin, c * n + thin, math.max(2, thin * 2), black)
        else -- the scramble: letter tiles, out of line
            local word = "PUZZLE"
            local c = math.floor(d / 6.7)
            local r = math.max(2, math.floor(c / 6))
            local ups = { 0.15, -0.1, 0.2, -0.15, 0.05, -0.05 }
            for k = 1, #word do
                local tx = x + math.floor((d - c * 6.4) / 2) + (k - 1) * math.floor(c * 1.08)
                local ty = y + math.floor(d / 2 - c / 2 + ups[k] * c)
                bb:paintRoundedRect(tx + 2, ty + 2, c, c, shade(0.55), r)
                bb:paintRoundedRect(tx, ty, c, c, shade(0.08), r)
                bb:paintBorder(tx, ty, c, c, math.max(1, thin), black, r)
                centred(bb, self:glyph(word:sub(k, k), math.floor(c * 0.55)), tx, ty, c)
            end
        end
    end

    local trophy = function(...) return Screen_.trophy(...) end

    function Page:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        local W, H = self.dimen.w, self.dimen.h
        local f = self.frame
        local black = Blitbuffer.COLOR_BLACK
        -- the board: a dark frame, chequered at its corners, a light playing field
        bb:paintRect(x, y, W, H, shade(0.75))
        local sq = f
        for k = 0, 5 do
            for _i, corner in ipairs({ { 0, 0 }, { W - sq * 6, 0 }, { 0, H - f }, { W - sq * 6, H - f } }) do
                if k % 2 == 0 then bb:paintRect(x + corner[1] + k * sq, y + corner[2], sq, f, Blitbuffer.COLOR_WHITE) end
            end
        end
        bb:paintRect(x + f, y + f, W - f * 2, H - f * 2, shade(0.06))
        bb:paintBorder(x + f, y + f, W - f * 2, H - f * 2, math.max(1, S(1)), black)
        -- the banner
        local b = self.banner
        bb:paintRoundedRect(x + b.x + 3, y + b.y + 3, b.w, b.h, shade(0.55), S(4))
        bb:paintRoundedRect(x + b.x, y + b.y, b.w, b.h, black, S(4))
        b.title:paintTo(bb, x + b.x + S(12), y + b.y + math.floor((b.h - b.title:getSize().h) / 2))
        b.date:paintTo(bb, x + b.x + S(24) + b.title:getSize().w, y + b.y + math.floor((b.h - b.date:getSize().h) / 2))
        if self.close then
            local c = self.close
            local cx, cy, r = x + c.x + math.floor(c.d / 2), y + c.y + math.floor(c.d / 2), math.floor(c.d / 2)
            fillDisc(bb, cx + 2, cy + 2, r, shade(0.55))
            fillDisc(bb, cx, cy, r, Blitbuffer.COLOR_WHITE)
            fillDisc(bb, cx, cy, r, black, math.max(1, S(1)))
            local arm = math.floor(r * 0.45)
            for d = -arm, arm do
                bb:paintRect(cx + d - 1, cy + d - 1, 3, 3, black)
                bb:paintRect(cx + d - 1, cy - d - 1, 3, 3, black)
            end
        end
        -- the parts' labels
        local margin = self.banner.x
        for _i, l in ipairs(self.labels) do
            l.widget:paintTo(bb, x + margin, y + l.y)
            if l.right then l.right:paintTo(bb, x + self.dimen.w - margin - (l.right_inset or 0) - l.right:getSize().w, y + l.y + l.widget:getSize().h - l.right:getSize().h) end
            bb:paintRect(x + margin, y + l.y + l.widget:getSize().h + S(3), self.dimen.w - margin * 2, 1, shade(0.5))
        end
        -- the pages' arrows (a black token each; grey at an end)
        if self.pager then
            local pg = self.pager
            for _i, side in ipairs({ "prev", "next" }) do
                local a = pg[side]
                local live = (side == "prev" and pg.page > 1) or (side == "next" and pg.page < pg.pages)
                local ax, ay, d = x + a.x, y + pg.y, pg.d
                bb:paintRoundedRect(ax, ay, d, d, live and black or shade(0.35), S(4))
                -- (a triangle, drawn as rows)
                local half = math.floor(d * 0.22)
                local cx, cy = ax + math.floor(d / 2), ay + math.floor(d / 2)
                for k = -half, half do
                    local len = half - math.abs(k) + 1
                    if side == "next" then bb:paintRect(cx - math.floor(half / 2), cy + k, len, 1, Blitbuffer.COLOR_WHITE)
                    else bb:paintRect(cx + math.floor(half / 2) - len + 1, cy + k, len, 1, Blitbuffer.COLOR_WHITE) end
                end
            end
        end
        -- the cards
        for _i, c in ipairs(self.cards) do
            local r = S(8)
            cardBox(bb, x + c.x, y + c.y, c.w, c.h, r)
            local name_h = c.name:getSize().h + (c.note and c.note:getSize().h or 0) + S(12)
            local d = math.min(c.w - S(24), c.h - name_h - S(20))
            local px, py = x + c.x + math.floor((c.w - d) / 2), y + c.y + S(12)
            self:picture(bb, c.kind, px, py, d)
            local ny = y + c.y + c.h - name_h + S(2)
            c.name:paintTo(bb, x + c.x + math.floor((c.w - c.name:getSize().w) / 2), ny)
            if c.note then c.note:paintTo(bb, x + c.x + math.floor((c.w - c.note:getSize().w) / 2), ny + c.name:getSize().h) end
            if Screen_.cardMark(c.how) == "open" then
                -- a game going: a ringed "play" mark over the card's corner (a finished game has no mark)
                local sr = math.max(S(10), math.floor(c.w / 10))
                local sx, sy = x + c.x + c.w - sr - S(4), y + c.y + sr + S(4)
                local GC = require("gzreader_gamecolour")
                GC.circle(bb, sx, sy, sr, GC.GREEN, black)
                fillDisc(bb, sx, sy, sr - math.max(2, S(2)), Blitbuffer.COLOR_WHITE)
                for _j, row in ipairs(Screen_.playMark(math.floor(sr * 0.9))) do
                    bb:paintRect(sx + row.x, sy + row.y, row.w, 1, black)
                end
            end
        end
        -- achievements: one panel, three parts side by side
        local ach = self.ach
        local ax, ay = x + ach.x, y + ach.y
        cardBox(bb, ax, ay, ach.w, ach.h, S(8))
        for _i, part in ipairs({ ach.parts.streak, ach.parts.latest }) do
            bb:paintRect(ax + part.x, ay + S(10), 1, ach.h - S(20), shade(0.35))
        end
        local bottom_y = ay + ach.h - S(8)
        -- the trophies: the cups won, newest first, standing on a shelf; the next one and how far
        local tro = ach.tro
        local tx0, ty0 = ax + S(10), ay + S(8)
        local tw = ach.parts.trophies.w - S(20)
        tro.title:paintTo(bb, tx0, ty0)
        tro.count:paintTo(bb, tx0 + tw - tro.count:getSize().w, ty0 + tro.title:getSize().h - tro.count:getSize().h)
        local below = tro.next:getSize().h + (tro.next_note and tro.next_note:getSize().h + S(12) or 0) + S(10)
        local shelf_y = ty0 + tro.title:getSize().h + S(6)
        local shelf_h = math.max(S(24), bottom_y - shelf_y - below)
        -- (every cup won on the shelf, up to twelve: smaller as there are more)
        local across = math.max(5, math.min(#tro.won + 1, 12))
        local cup = math.max(S(14), math.min(shelf_h - S(8), math.floor(tw / across) - S(4)))
        local fit = math.max(1, math.floor(tw / (cup + S(4))))
        local shown = math.min(#tro.won, fit)
        -- (room left on the shelf: the next cup to win, as an outline)
        for i = 1, math.min(fit, shown + 1) do
            local t = tro.won[i]
            trophy(bb, tx0 + (i - 1) * (cup + S(4)), shelf_y + shelf_h - cup - math.max(4, S(5)), cup, cup, t ~= nil)
        end
        bb:paintRect(tx0 - S(4), shelf_y + shelf_h - math.max(4, S(5)), tw + S(8), math.max(4, S(5)), shade(0.65))
        local ny = shelf_y + shelf_h + S(6)
        tro.next:paintTo(bb, tx0, ny)
        ny = ny + tro.next:getSize().h + S(4)
        if tro.next_frac then
            local bh = math.max(S(8), 6)
            bb:paintRoundedRect(tx0, ny, tw, bh, Blitbuffer.COLOR_WHITE, math.floor(bh / 2))
            if tro.next_frac > 0 then bb:paintRoundedRect(tx0, ny, math.max(bh, math.floor(tw * tro.next_frac)), bh, black, math.floor(bh / 2)) end
            bb:paintBorder(tx0, ny, tw, bh, math.max(1, S(1)), black, math.floor(bh / 2))
            ny = ny + bh + S(3)
            if tro.next_note and ny + tro.next_note:getSize().h <= bottom_y + S(4) then tro.next_note:paintTo(bb, tx0, ny) end
        end
        -- this week: the days running, big; a square a day
        local st = ach.streak
        local sx0 = ax + ach.parts.streak.x + S(10)
        local sw = ach.parts.streak.w - S(20)
        local ly = ay + S(8)
        st.title:paintTo(bb, sx0, ly)
        ly = ly + st.title:getSize().h + S(6)
        st.big:paintTo(bb, sx0, ly)
        st.sum:paintTo(bb, sx0 + st.big:getSize().w + S(6), ly + st.big:getSize().h - st.sum:getSize().h - S(2))
        ly = ly + st.big:getSize().h + S(2)
        st.total:paintTo(bb, sx0, ly)
        ly = ly + st.total:getSize().h + S(8)
        local sg = math.max(2, S(3))
        local wsq = math.floor((sw - sg * 6) / 7)
        local letter_h = st.week[1].letter:getSize().h
        local sh = math.max(S(10), math.min(wsq, bottom_y - ly - letter_h - S(3)))
        for i, d in ipairs(st.week) do
            local qx = sx0 + (i - 1) * (wsq + sg)
            if d.n and d.n > 0 then bb:paintRoundedRect(qx, ly, wsq, sh, black, S(3))
            elseif d.future then bb:paintBorder(qx, ly, wsq, sh, math.max(1, S(1)), shade(0.25), S(3))
            else bb:paintBorder(qx, ly, wsq, sh, math.max(1, S(2)), shade(0.45), S(3)) end
            if ly + sh + S(2) + letter_h <= bottom_y + S(6) then
                d.letter:paintTo(bb, qx + math.floor((wsq - d.letter:getSize().w) / 2), ly + sh + S(2))
            end
        end
        -- the latest finishes: when, then what, as many as fit
        local lx0 = ax + ach.parts.latest.x + S(10)
        local lw = ach.parts.latest.w - S(20)
        ly = ay + S(8)
        st.latest_title:paintTo(bb, lx0, ly)
        ly = ly + st.latest_title:getSize().h + S(6)
        if st.none then st.none:paintTo(bb, lx0, ly) end
        for _i, l in ipairs(st.lines) do
            local lh = l.day:getSize().h + l.what:getSize().h
            if ly + lh > bottom_y then break end
            l.day:paintTo(bb, lx0, ly)
            l.what:paintTo(bb, lx0, ly + l.day:getSize().h)
            ly = ly + lh + S(3)
            bb:paintRect(lx0, ly - S(2), lw, 1, shade(0.3))
            ly = ly + S(2)
        end
        -- friends: a strip under the panel
        local fr = self.friends
        if fr then
            cardBox(bb, x + fr.x, y + fr.y, fr.w, fr.h, S(8))
            local fy = y + fr.y + math.floor((fr.h - fr.title:getSize().h) / 2)
            fr.title:paintTo(bb, x + fr.x + S(10), fy)
            fr.note:paintTo(bb, x + fr.x + S(24) + fr.title:getSize().w, y + fr.y + math.floor((fr.h - fr.note:getSize().h) / 2))
            local lb = self.leader
            if lb then
                cardBox(bb, x + lb.x, y + lb.y, lb.w, lb.h, S(8))
                lb.label:paintTo(bb, x + lb.x + math.floor((lb.w - lb.label:getSize().w) / 2), y + lb.y + math.floor((lb.h - lb.label:getSize().h) / 2))
            end
        end
        -- the frame round what Press would open
        if self.keys then
            local t = self.items[self.focus]
            if t then bb:paintBorder(x + t.x - S(4), y + t.y - S(4), t.w + S(8), t.h + S(8), math.max(3, S(3)), black, S(10)) end
        end
        if self.hint then self.hint.widget:paintTo(bb, x + margin, y + self.hint.y) end
    end

    function Page:rebuild()
        if self.closed then return end
        self:build()
        UIManager:setDirty(self, "ui")
    end

    --- Open a puzzle game on its set (its page has that one puzzle).
    function Page:open(kind)
        local set = Board().playing(self.plugin, kind)
        if not set then return true end
        PzScreen().show(self.plugin, kind, { set = set, kinds = { kind } })
        return true
    end

    --- Start a new game of `kind`. A word game: on its last theme again (`same`, when it has one), else it asks
    --- for its theme first.
    function Page:newGame(kind, same)
        local plugin = self.plugin
        local function again() if not self.closed then self:rebuild() end end
        local tbl = Screen_.TABLES[kind]
        if tbl then
            require(tbl[1]).deal(plugin)
            require(tbl[2]).show(plugin, { on_close = again })
        elseif kind == "maze" or kind == "sudoku" then
            Board().start(plugin, kind, kind == "maze" and Board().mazeSet() or Board().sudokuSet())
            again()
            self:open(kind)
        elseif same and Board().again(plugin, kind) then
            again()
            self:open(kind)
        else
            self:pickTheme(kind)
        end
        return true
    end

    --- A word game on a theme chosen now: a new game on it.
    function Page:pickTheme(kind)
        Screen_.chooseTheme(self.plugin, kind, function()
            if not self.closed then self:rebuild() end
            self:open(kind)
        end)
        return true
    end

    --- Go on with the game of `kind` as it stands.
    function Page:continue(kind)
        local plugin = self.plugin
        local function again() if not self.closed then self:rebuild() end end
        local tbl = Screen_.TABLES[kind]
        if tbl then require(tbl[2]).show(plugin, { on_close = again })
        else self:open(kind) end
        return true
    end

    --- A game's card pressed: its menu (Screen_.cardMenu).
    function Page:play(kind)
        self.asking = Screen_.cardMenu(self.plugin, kind, self)
        return true
    end

    function Page:viewer(title, text)
        UIManager:show(require("ui/widget/textviewer"):new{ title = title, text = text, justified = false })
        return true
    end

    function Page:at_(px, py)
        local c = self.close
        if c and px >= c.x - S(8) and px < c.x + c.d + S(8) and py >= c.y - S(8) and py < c.y + c.d + S(8) then return "close" end
        local pg = self.pager
        if pg and py >= pg.y - S(10) and py < pg.y + pg.d + S(10) then
            if px >= pg.prev.x - S(10) and px < pg.prev.x + pg.d + S(5) then return "prev" end
            if px >= pg.next.x - S(5) and px < pg.next.x + pg.d + S(10) then return "next" end
        end
        for i, t in ipairs(self.items) do
            if px >= t.x and px < t.x + t.w and py >= t.y and py < t.y + t.h then return i end
        end
    end

    function Page:onGbTap(_arg, ges)
        local what = self:at_(ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y)
        if what == "close" then return self:onGbClose() end
        if what == "prev" then return self:turn(-1) end
        if what == "next" then return self:turn(1) end
        if what then return self.items[what].run() end
        return true
    end

    function Page:onGbSwipe(_arg, ges)
        local Paper = require("gzreader_dailyscreen")
        if Paper.pulledDown(ges) then return Paper.openPanel(self.plugin) end
        -- (sideways: the games' next or last page)
        if ges.direction == "west" then return self:turn(1) end
        if ges.direction == "east" then return self:turn(-1) end
        return false
    end

    --- Turn to the games' next (`by` 1) or last (-1) page; nothing at an end. With keys the mark goes to the page's first game.
    function Page:turn(by)
        local to = Screen_.page_no + by
        if to < 1 or to > Screen_.pages() then return true end
        Screen_.page_no = to
        self.focus = 1
        self:build()
        UIManager:setDirty(self, "ui")
        return true
    end

    function Page:onGbTurn(by) return self:turn(by) end

    function Page:onGbMove(side)
        local cur = self.items[self.focus]
        if not cur then return true end
        local best, best_d
        for i, t in ipairs(self.items) do
            if i ~= self.focus then
                local ok
                if side == "e" then ok = t.row == cur.row and t.x > cur.x
                elseif side == "w" then ok = t.row == cur.row and t.x < cur.x
                elseif side == "s" then ok = t.row == cur.row + 1
                else ok = t.row == cur.row - 1 end
                if ok then
                    local d = math.abs(t.x + t.w / 2 - (cur.x + cur.w / 2)) + math.abs(t.y - cur.y)
                    if not best_d or d < best_d then best, best_d = i, d end
                end
            end
        end
        if best then
            self.focus = best
            UIManager:setDirty(self, "ui")
        elseif cur.kind and (side == "e" or side == "w") then
            -- (off the end of a row of games: the next or the last page)
            return self:turn(side == "e" and 1 or -1)
        end
        return true
    end

    function Page:onGbPress()
        local t = self.items[self.focus]
        if t then return t.run() end
        return true
    end

    function Page:onGbPanel() return require("gzreader_dailyscreen").openPanel(self.plugin, "Menu") end

    -- (the Home key: out of the board, and a game opened from it, to Home)
    function Page:onGbHome() return require("gzreader_tabs").goHome(self) end

    function Page:onGbClose()
        UIManager:close(self, "full")
        return true
    end

    function Page:onCloseWidget()
        self.closed = true
        self:freeWidgets()
        if Screen_.instance == self then Screen_.instance = nil end
        pcall(function() self.plugin:save() end)
        Screen_.redrawHome()
    end

    return Page
end

--- Open the game board.
function Screen_.show(plugin)
    if Screen_.instance and not Screen_.instance.closed then return Screen_.instance end
    local self = pageClass():new{ plugin = plugin }
    Screen_.instance = self
    -- (its own refresh of the whole screen: a menu closing over it refreshes only where the menu was)
    UIManager:show(self, "full")
    require("gzreader_log").info("game board: opened")
    return self
end

---------------------------------------------------------------- Settings → Home and tabs → Game board

function Screen_.settingsItems(plugin)
    local B = Board()
    return {
        {
            text = _("Game board on Home's bookshelf"),
            help_text = _("A box of puzzles stands on Home's bookshelf beside the daily paper (Home's Bookshelf view). Tap it to see its lid, again to open it: the daily paper's puzzles of the day, and a crossword, a word search, a word scramble and a maze on a theme you choose: words from the book you're reading or several of your books, the season, a category, or a theme the AI finds in your books. With achievements and a history of the puzzles you've finished. Everything is made on this Kindle; only asking the AI for a theme sends anything (your books' titles and authors, to the AI service you set up)."),
            checked_func = function() return B.enabled(plugin) end,
            callback = function()
                B.setEnabled(plugin, not B.enabled(plugin))
                Screen_.redrawHome()
            end,
        },
        {
            text = _("Show me on the hub's leaderboard"),
            help_text = _("On a Kindle joined to a Device hub: how many puzzles and games you finish (this week, this month, all told), your best times and your days running go to the hub's leaderboard, which everyone on your hub can see. Off: you aren't on it (the numbers still keep your achievements here)."),
            checked_func = function() return not B.store(plugin).leaderboard_off end,
            callback = function()
                local st = B.store(plugin)
                st.leaderboard_off = not st.leaderboard_off or nil
                plugin:save()
            end,
        },
        { text = _("Open the game board"), keep_menu_open = true, callback = function() Screen_.show(plugin) end },
    }
end

return Screen_
