--[[
Home as a widget board: one of the views of the Home tab (on Home: quick panel →
View → Widget board, beside Bookshelf, the lists and Tiles; gzreader_homemenu.lua).
It took the place of the Desk view (2026-12): a Kindle whose Home was a desk has
the board.

The shelf Home shows your books; the board shows your day as cards, the way BookOrbit's
own KOReader plugin lays out its Home (its look only: none of its code): a greeting and
the day; the book you're reading on a black card (cover, how far, Resume) with small
tiles beside it (Streak, This week, the year's goal, the house); then wide cards two to a
row (Also reading, Calendar, the Daily paper on grey, Notes, Discover); any more small
tiles (Recipes, Games) in a row at the foot. White cards, rounded, a thin line round each.
Each card opens what it is (tap, the 5-way, or its letter); a book of a list, a note and
＋ open their own. A card whose service isn't set up isn't there; the rest close up.
Home keeps its status bar; the tab bar is drawn as pages while Home is the board
(ZenOS's navbar.lua: ‹ a dot a page, the page's name ›).

- HB.things(plugin, ctx): what's on the board, with what each says and opens.
- HB.layout(ids, w, h, s): where each goes (pure: tested in run_tests.lua).
- HB.Page: the drawing. One of Home's rows (ZenOS's home_page.lua builds it
  as its only row when the setting is on: resolve_rows), so Home's own
  status bar, 5-way, letters and tab bar are as on the shelf Home.
- A hold on the board: which cards are on it (HB.editMenu).

Black, white and greys on every screen. Nothing here is fetched but the house, asked
again while the board is shown and Wi-Fi is on already; everything else is drawn
from what's kept on the device (the reading numbers and Discover: the book server's,
as the reading stats page keeps them: gzreader_grimstats.lua).
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen = Device.screen
local function S(px) return Screen:scaleBySize(px) end

local HB = {
    ID = "gz_board",
    SETTING = "gzreader_home_board",
    OLD_SETTING = "gzreader_home_desk",     -- (the Desk view's: moved once, HB.migrate)
    HIDDEN = "gzreader_board_hidden",
    OLD_HIDDEN = "gzreader_desk_hidden",
    NOTES = 3,          -- notes on the Notes card (as many as fit)
    CHECK = 5,          -- seconds between looks at whether the day's files changed (Page:paintTo)
    DISCOVER = 6,       -- books on Discover's card (as many as fit)
    EVENTS = 3,         -- events on the calendar's card
    BOOKS = 4,          -- books read lately on the last card (as many as fit)
    HOUSE_EVERY = 120,  -- seconds between asking Home Assistant while the board is shown (and Wi-Fi is on)
}

--- ZenOS's Home (its page's functions), or nil.
local function home_api()
    local ok, home = pcall(function() return require("common/shared_state").get(require("gzreader_tabs").zen(), "home") end)
    return ok and type(home) == "table" and home or nil
end

function HB.privacyChanged()
    local home = home_api()
    if home and home.rebuildActive then home.rebuildActive() end
end

--- A Kindle whose Home was a desk has the board; what was taken off the desk stays off the
--- board (the parts with the same names). Once: the Desk view's settings are gone after it.
function HB.migrate()
    local gs = rawget(_G, "G_reader_settings")
    if not gs then return false end
    local moved = false
    if gs:has(HB.OLD_SETTING) then
        if gs:isTrue(HB.OLD_SETTING) and not gs:has(HB.SETTING) then gs:makeTrue(HB.SETTING) end
        gs:delSetting(HB.OLD_SETTING)
        moved = true
    end
    local old = gs:readSetting(HB.OLD_HIDDEN)
    if old ~= nil then
        if type(old) == "table" and gs:readSetting(HB.HIDDEN) == nil then
            local keep = {}
            for _i, p in ipairs(HB.PARTS) do if old[p.id] then keep[p.id] = true end end
            if next(keep) then gs:saveSetting(HB.HIDDEN, keep) end
        end
        gs:delSetting(HB.OLD_HIDDEN)
        moved = true
    end
    if moved then Log.info("home board: the Desk view's settings moved to the board") end
    return moved
end

function HB.enabled()
    local gs = rawget(_G, "G_reader_settings")
    if gs ~= nil and not HB.migrated then
        HB.migrated = true
        pcall(HB.migrate)
    end
    return gs ~= nil and gs:isTrue(HB.SETTING)
end

function HB.set(on)
    local gs = rawget(_G, "G_reader_settings")
    if not gs then return false end
    -- (the Library comes and goes with the board: where Downloads or the Catalog's tab is showing,
    -- that tab is opened again as the Library, or as the Catalog; gzreader_library.reopen)
    local okl, Lib = pcall(require, "gzreader_library")
    local changed = (gs:isTrue(HB.SETTING)) ~= (on and true or false)
    local where = okl and changed and Lib.tabShowing() or nil
    if on then gs:makeTrue(HB.SETTING) else gs:makeFalse(HB.SETTING) end
    Log.info("home: as a widget board", on and "on" or "off")
    -- (the tab bar is a strip of pages while Home is the board, and of a different height: Home is a
    -- page as tall as the screen less the bar, so it's closed and opened again as the Home tab opens
    -- it; the books' page under it gets its bar put in again the same way)
    local ok, err = pcall(function()
        local Home = home_api()
        local reinject, open = rawget(_G, "__ZEN_UI_REINJECT_FM_NAVBAR"), rawget(_G, "__ZEN_UI_NAVBAR_OPEN_TAB")
        local at_home = HB.atHome()
        if type(reinject) == "function" then reinject() end
        if at_home and Home and type(Home.closeAll) == "function" and type(open) == "function" then
            Home.closeAll(true)
            open("home")
        elseif Home and Home.rebuildActive then
            Home.rebuildActive()
        end
        if where and not at_home then Lib.reopen(where) end
    end)
    if not ok then Log.warn("home board: Home not drawn again:", tostring(err)) end
    return on == true
end

--- Whether Home is the tab shown (nothing over it).
function HB.atHome()
    local Home = home_api()
    local ok, on = pcall(function() return Home ~= nil and type(Home.isActiveOnTop) == "function" and Home.isActiveOnTop() end)
    return ok and on == true
end

---------------------------------------------------------------- what's on the board

local function plugin_of()
    local ok, FM = pcall(require, "apps/filemanager/filemanager")
    return ok and FM.instance and FM.instance.gzreader or nil
end

local function try(fn, ...)
    local ok, a = pcall(fn, ...)
    if ok then return a end
    Log.warn("home board:", tostring(a))
    return nil
end

--- A book's place as "38%" (from 0.38, or 38).
function HB.percent(v)
    v = tonumber(v)
    if not v then return nil end
    if v <= 1 then v = v * 100 end
    return math.floor(math.max(0, math.min(100, v)) + 0.5) .. "%"
end

--- The first words of a note for its sticky: its text without Markdown marks or its tags-only lines.
function HB.noteText(m)
    local Sticky = require("gzreader_sticky")
    local out = {}
    for line in tostring(m.content or ""):gmatch("[^\n]+") do
        if not Sticky.tagsOnly(line) and not line:match("^%s*!%[") then
            -- (a heading's marks, a checklist's box and a list's dash off, then Markdown's)
            local bare = line:gsub("^%s*#+%s+", ""):gsub("^%s*[%-%*]%s+%[[ xX]%]%s*", ""):gsub("^%s*[%-%*]%s+", "")
            local plain = Sticky.plain(bare):gsub("^%s+", "")
            if plain ~= "" then out[#out + 1] = plain end
        end
        if #out >= 4 then break end
    end
    return table.concat(out, " ")
end

HB.STORY = 420    -- bytes of the front page's story on the paper
HB.RECIPES = 6    -- recipes named on the recipe box's card

--- How story `item` (the daily paper's) starts: its words on one line, cut at a word; nil with none.
function HB.storyText(item)
    local text = type(item) == "table" and type(item.text) == "string" and item.text or ""
    text = text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    if text == "" then return nil end
    if #text <= HB.STORY then return text end
    local cut = text:sub(1, HB.STORY)
    -- (not through a UTF-8 character, then back to the last whole word)
    cut = cut:gsub("[\192-\255][\128-\191]*$", ""):gsub("%s+%S*$", "")
    return cut .. "…"
end

--- The first recipes of the saved list `list` (gzreader_mealie.lua's), by name: at most HB.RECIPES.
function HB.recipeNames(list)
    local out = {}
    for _i, r in ipairs(type(list) == "table" and type(list.items) == "table" and list.items or {}) do
        if #out >= HB.RECIPES then break end
        local name = type(r) == "table" and type(r.name) == "string" and r.name:gsub("%c", " "):gsub("^%s+", ""):gsub("%s+$", "") or ""
        if name ~= "" then out[#out + 1] = name end
    end
    return out
end

--- What's on the board: { { id, … what it says …, open = function }, … }, in the order
--- of the board's places. `plugin`: GZreader; `ctx`: Home's row context (data, openBook).
--- A card that isn't set up isn't in the list.
function HB.things(plugin, ctx)
    local out = {}
    local function add(t) out[#out + 1] = t end
    -- (the books' page: the Library, which Downloads and the Catalog are while Home is the board)
    local function tab(id) return function() local open = rawget(_G, "__ZEN_UI_NAVBAR_OPEN_TAB"); if open then open(id == "books" and "ct_grimmory" or id) end end end

    -- the book you're reading (or a way to the books, with none yet)
    local book = ctx and ctx.data and type(ctx.data.getFeaturedBook) == "function"
        and try(function() return ctx.data:getFeaturedBook("recently_read", "default", false) end) or nil
    if book and book.path then
        add({ id = "book", title = book.title, by = book.authors, percent = HB.percent(book.percent_finished or book.percent),
            cover = book.cover_bb, -- (Home's own picture of it: not ours to free)
            path = book.path, -- (Home has no picture of it: the book's own cover, HB.bookCover)
            open = function() if ctx.openBook then ctx.openBook(book.path) end end })
    else
        add({ id = "book", title = _("No book open yet"), by = _("Your books are on the Downloads tab."), open = tab("books") })
    end
    local reading = book and book.path or nil
    local function books_card()
        local books = HB.recentBooks(ctx, reading)
        if #books > 0 then add({ id = "books", label = _("Read lately"), books = books, open = tab("books") }) end
    end
    if not plugin then
        books_card()
        return out
    end

    -- the calendar
    local Cal = try(require, "gzreader_calendar")
    if Cal and try(Cal.hasSources, plugin) then
        Cal.plugin = plugin
        if not Cal.events then pcall(Cal.loadCache) end
        local now = os.time()
        local lines, dots = {}, {}
        for _i, ev in ipairs(try(Cal.upcoming, Cal.events or {}, now, HB.EVENTS, 2) or {}) do
            -- (each event's dot in its calendar's colour, on a colour screen)
            dots[#lines + 1] = try(Cal.colorOf, plugin, ev) or false
            lines[#lines + 1] = (try(Cal.cardWhen, ev, now) or "") .. "  " .. tostring(ev.title or "")
        end
        add({ id = "calendar", label = _("Calendar"), month = os.date("%B", now), day = tostring(tonumber(os.date("%d", now))), weekday = os.date("%A", now),
            lines = lines, dots = dots, open = function() Cal.show(plugin) end })
    end

    -- today's paper
    local Daily = try(require, "gzreader_daily")
    if Daily and try(Daily.enabled, plugin) then
        local edition = try(Daily.load)
        local front = edition and try(Daily.front, edition, 1) or {}
        local n = edition and try(Daily.count, edition) or 0
        add({ id = "paper", label = _("Daily paper"), headline = front[1] and front[1].title or _("No paper yet"),
            story = front[1] and HB.storyText(front[1].item) or nil, -- (how the front page's story starts)
            foot = n > 0 and T(_("%1 stories"), n) or nil,
            open = function() require("gzreader_dailyscreen").show(plugin) end })
    end

    -- Memos: the latest notes, with Write, Draw and Journal. With the passcode on Notes only (gzreader_lock.lua) the
    -- card stays, its notes not shown: a tap, Write or Draw asks for the passcode first (the owner, 2026-12-19).
    local Notes = try(require, "gzreader_notes")
    local lock = package.loaded.gzreader_lock
    local locked = lock and lock.private() or false
    if Notes and try(function() return Notes.client(plugin):isConnected() end) then
        -- (the Notes tab's own list when it's been opened: newer than the file)
        local list = type(Notes.notes) == "table" and #Notes.notes > 0 and Notes.notes or nil
        if not list and not locked then
            local cache = try(function() return require("gzreader_memos").loadCache() end)
            list = cache and type(cache.notes) == "table" and cache.notes or {}
        end
        if locked then list = {} end
        local notes, count = {}, 0
        for _i, m in ipairs(list) do
            if type(m) == "table" and not m.archived and not m.parent then
                count = count + 1
                local words = #notes < HB.NOTES and HB.noteText(m) or ""
                if words ~= "" then notes[#notes + 1] = { text = words, open = function() Notes.showNote(plugin, m) end } end
            end
        end
        -- (a new note on a page of its own: its words typed; the sticky note to scribble on is the quick panel's)
        local actions = { { id = "write", label = _("Write"), open = function() Notes.edit(plugin, nil) end } }
        if try(Notes.canDraw, plugin) then actions[#actions + 1] = { id = "draw", label = _("Draw"), open = function() Notes.draw(plugin) end } end
        actions[#actions + 1] = { id = "journal", label = _("Journal"), open = function() Notes.journal(plugin) end }
        add({ id = "notes", label = _("Notes"), notes = notes, actions = actions, locked = locked or nil,
            foot = count == 1 and _("1 note") or count > 1 and T(_("%1 notes"), count) or nil,
            open = function() Notes.show(plugin) end })
    end

    -- the house, the recipe box, the game board
    local House = try(require, "gzreader_house")
    if House and try(function() return House.client(plugin):isConnected() end) then
        -- (how the house is: the last kept, asked for again while the board is shown: HB.houseTick)
        add({ id = "house", label = _("House"), status = HB.houseStatus(try(function() return require("gzreader_homeassistant").loadCache() end)),
            open = function() House.show(plugin) end })
    end
    local Recipes = try(require, "gzreader_recipes")
    if Recipes and try(function() return Recipes.client(plugin):isConnected() end) then
        local list = try(function() return require("gzreader_mealie").loadList() end)
        local n = list and (list.total or #list.items) or nil
        add({ id = "recipes", label = _("Recipes"), foot = n and n > 0 and T(_("%1 recipes"), n) or nil,
            names = HB.recipeNames(list), -- (the first few recipes of the box, as they're listed)
            open = function() Recipes.show(plugin) end })
    end
    local Games = try(require, "gzreader_gameboard")
    if Games and try(Games.enabled, plugin) then
        add({ id = "games", label = _("Game board"), lines = HB.gameLines(plugin, Games),
            open = function() require("gzreader_gameboardscreen").show(plugin) end })
    end

    -- music: what plays, with previous, play / pause and next; nothing playing: the way to its library
    local Touch = try(require, "gzreader_touch")
    local M = try(require, "gzreader_music")
    -- (a podcast's episode in the player is the Podcasts card's)
    local music_now = M and M.current
    if music_now and type(music_now.c) == "table" and music_now.c.kind == "podcast" then music_now = nil end
    if M and Touch and try(Touch.player) and (music_now or (type(plugin.store.plex) == "table" and plugin.store.plex.token)) then
        local p = music_now
        local track = p and try(function() return p:track() end) or nil
        local function player() require("gzreader_musictab").open(plugin) end
        local function act(fn) return function() if M.current then pcall(fn, M.current) end; HB.again() end end
        add({ id = "music", label = _("Music"), title = track and track.title or nil,
            by = track and (track.artist or (p.c and (p.c.artist or p.c.title))) or nil, playing = p and p.playing == true or false,
            actions = p and { prev = act(function(pl) pl:step(-1) end), toggle = act(function(pl) pl:toggle() end), next = act(function(pl) pl:step(1) end) } or nil,
            open = player })
    end

    -- podcasts (PinePods): the episode playing or to go on with, with back 15 s, play / pause and on 30 s
    local Pod = try(require, "gzreader_podcasts")
    if Pod and M and try(Pod.available) and try(function() return Pod.client(plugin):isConnected() end) then
        local now = try(Pod.now, plugin)
        local ep = now and now.ep or nil
        local function open_tab() Pod.show(plugin) end
        local function skip(by)
            return function()
                local pl = Pod.current()
                if pl then pcall(pl.seekTo, pl, math.max(0, (pl:position() or 0) + by * 1000)) end
                HB.again()
            end
        end
        add({ id = "podcasts", label = _("Podcasts"), title = ep and ep.title or nil, by = ep and ep.show or nil,
            playing = now and now.playing or false, started = now and (now.now or now.s > 0) or false,
            share = ep and ep.length and now.s > 0 and math.min(1, now.s / ep.length) or nil,
            left = ep and try(Pod.leftText, ep, now.s) or nil,
            actions = ep and {
                prev = now.now and skip(-Pod.BACK) or nil,
                toggle = function()
                    local pl = Pod.current()
                    if pl then pcall(pl.toggle, pl) else Pod.play(plugin, ep) end
                    HB.again()
                end,
                next = now.now and skip(Pod.AHEAD) or nil,
            } or nil,
            open = open_tab })
    end

    -- your reading, as the book server keeps it (the reading stats page's numbers): streak, this week, the year's goal
    local GS = try(require, "gzreader_grimstats")
    if GS and plugin.api and try(function() return plugin.api:isPaired() end) then
        local all = try(GS.all, plugin) or {}
        local v, d = all.values or {}, all.detail or {}
        local function stats() require("gzreader_statspage").show(plugin) end
        if tonumber(v.streak) then add({ id = "streak", label = _("Day streak"), days = tonumber(v.streak), open = stats }) end
        if tonumber(v.week_time) then
            add({ id = "week", label = _("This week"), seconds = tonumber(v.week_time), days = HB.weekDays(d.days, os.time()), open = stats })
        end
        if type(d.goal) == "table" and tonumber(d.goal.books) then
            add({ id = "goal", label = _("Goal"), done = tonumber(d.goal.done) or 0, of = tonumber(d.goal.books), year = d.goal.year, open = stats })
        end
        -- Discover: a book from the library, another each day
        local found = type(d.discover) == "table" and d.discover or {}
        if #found > 0 then
            local pick = found[(tonumber(os.date("%j")) or 0) % #found + 1]
            local function page_of(found_book) return function() require("gzreader_bookpage").show(require("gzreader_browser"):new(plugin), found_book) end end
            -- (and the ones after it beside it, as many as the card has room for)
            local picks = {}
            for i = 0, math.min(#found, HB.DISCOVER) - 1 do
                local b = found[((tonumber(os.date("%j")) or 0) + i) % #found + 1]
                picks[#picks + 1] = { id = b.id, title = b.title, by = b.author, open = page_of(b) }
            end
            -- (the card's title: all of them as a list, a tap on one for its page)
            -- (in the Library tab, under its row of keys, as a list Browse opens: the books' order, what's shown, covers or a list)
            local function show_all()
                require("gzreader_browser").openInLibrary(plugin, _("Discover"), function(br)
                    local items = {}
                    for _i, b in ipairs(found) do items[#items + 1] = br:bookItem(b) end
                    return items
                end)
            end
            add({ id = "discover", label = _("Discover"), title = pick.title, by = pick.author, picks = picks, open = page_of(pick), all = show_all })
            -- (their covers, the ones the lists haven't fetched yet: only with Wi-Fi on already; drawn when they've come)
            try(function()
                local wanted = {}
                for i, pk in ipairs(picks) do wanted[i] = { id = pk.id } end
                require("gzreader_covers").fetch(plugin, wanted, function(got) if (tonumber(got) or 0) > 0 then HB.again() end end)
            end)
        end
        -- the year in reading: a square a day, darker the more you read
        local year = HB.yearGrid(d.days, os.time())
        if year then
            year.id, year.label, year.open = "year", _("Year in reading"), stats
            year.streak_best = tonumber(v.longest_streak)
            add(year)
        end
    end

    books_card()

    -- the quick panel's switches on the board: Wi-Fi, night mode… (a tap on one: as in the panel; elsewhere: the panel)
    local Panel = try(require, "gzreader_panel")
    local quick = Panel and HB.quickTiles(try(Panel.controls, plugin)) or {}
    if #quick > 0 then
        local keys = {}
        for i, tl in ipairs(quick) do
            keys[i] = { id = tl.id, icon = tl.icon, label = tl.label, on = tl.on == true,
                open = function() pcall(tl.run); Log.info("home board: quick key", tostring(tl.id)); HB.again() end }
        end
        add({ id = "quick", label = _("Quick keys"), keys = keys, open = function() Panel.show(plugin) end })
    end
    return out
end

--- The quick panel's tiles the board's Quick keys card shows (pure): these, in this order, four at most.
HB.QUICK = { "wifi", "bluetooth", "night", "autolight", "rotate", "sleep" }
function HB.quickTiles(tiles)
    local by = {}
    for _i, tl in ipairs(type(tiles) == "table" and tiles or {}) do
        if type(tl) == "table" and tl.id and tl.run and not by[tl.id] then by[tl.id] = tl end
    end
    local out = {}
    for _i, id in ipairs(HB.QUICK) do
        if by[id] and #out < 4 then out[#out + 1] = by[id] end
    end
    return out
end

--- The year's days as the heat map draws them (pure). `days` = { start = "YYYY-MM-DD", minutes = { … a
--- day each, oldest first } } (the book server's reading year); nil when it keeps none.
--- → { cols = weeks across, cells = { { col, row, level } … one a day: row 1 Monday … 7 Sunday,
--- level 0 (nothing read) to 4 (the most) }, months = { { col, name } … where each month begins },
--- minutes, read_days, best = the longest run of days read, per_day = minutes on a day read }.
function HB.yearGrid(days, now)
    if type(days) ~= "table" or type(days.minutes) ~= "table" or #days.minutes == 0 then return nil end
    local mins = days.minutes
    local y, m, d = tostring(days.start or ""):match("^(%d+)-(%d+)-(%d+)")
    local first
    if y then first = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }) end
    first = first or ((now or os.time()) - (#mins - 1) * 86400)
    local most = 0
    for _i, v in ipairs(mins) do most = math.max(most, tonumber(v) or 0) end
    local offset = (os.date("*t", first).wday + 5) % 7 -- (Monday 0 … Sunday 6: where the first day sits in its week)
    local out = { cells = {}, months = {}, minutes = 0, read_days = 0, best = 0, cols = math.ceil((offset + #mins) / 7) }
    local run, last_month = 0, nil
    for i, v in ipairs(mins) do
        v = math.max(0, tonumber(v) or 0)
        local at = offset + i - 1
        local col = math.floor(at / 7) + 1
        local level = v <= 0 and 0 or math.max(1, math.min(4, math.ceil(v / most * 4)))
        out.cells[i] = { col = col, row = at % 7 + 1, level = level }
        out.minutes = out.minutes + v
        if v > 0 then
            out.read_days = out.read_days + 1
            run = run + 1
            out.best = math.max(out.best, run)
        else
            run = 0
        end
        local t = os.date("*t", first + (i - 1) * 86400)
        if t.month ~= last_month then
            -- (the first one only where a whole month begins, so its name isn't cut by the next)
            if last_month or t.day <= 7 then out.months[#out.months + 1] = { col = col, name = os.date("%b", first + (i - 1) * 86400) } end
            last_month = t.month
        end
    end
    out.per_day = out.read_days > 0 and math.floor(out.minutes / out.read_days + 0.5) or 0
    return out
end

--- Home asked to draw the board again (what a card shows changed: the music's play / pause, another track).
function HB.again()
    if HB.asked_again then return end
    HB.asked_again = true
    require("ui/uimanager"):nextTick(function()
        HB.asked_again = nil
        if not HB.atHome() then return end
        local ok, res = pcall(function() local Home = home_api(); return Home and Home.rebuildActive() end)
        if not ok or res ~= true then Log.warn("home board: not drawn again:", tostring(res)) end
    end)
end

--- This week's minutes a day, Monday first, up to today ({ 30, 52, 0, 44 }), from the days the
--- server keeps (`days` = { minutes = { … oldest first, ending today } }); nil when it keeps none. Pure.
function HB.weekDays(days, now)
    local mins = type(days) == "table" and type(days.minutes) == "table" and days.minutes or nil
    if not mins or #mins == 0 then return nil end
    local since_monday = (os.date("*t", now).wday + 5) % 7 -- Monday 0 … Sunday 6
    local out = {}
    for back = since_monday, 0, -1 do
        out[#out + 1] = math.max(0, tonumber(mins[#mins - back]) or 0)
    end
    return out
end

--- A length of time, short: "4 h 10", "45 min". Pure.
function HB.shortTime(seconds)
    local mins = math.floor((tonumber(seconds) or 0) / 60 + 0.5)
    if mins < 60 then return T(_("%1 min"), mins) end
    return T(_("%1 h %2"), math.floor(mins / 60), string.format("%02d", mins % 60))
end

--- What the game board's card says: each game that's been begun or finished, on what ("Crossword: Winter").
HB.GAME_NAMES = { cross = _("Crossword"), words = _("Word search"), scramble = _("Scramble"), maze = _("Maze") }
function HB.gameLines(plugin, Games)
    local out = {}
    for _i, kind in ipairs(type(Games.GAMES) == "table" and Games.GAMES or {}) do
        local state, set = Games.progress(plugin, kind)
        if state == "started" or state == "done" then
            local name = HB.GAME_NAMES[kind] or tostring(kind)
            local on = type(set) == "table" and type(set.title) == "string" and set.title ~= name and set.title or nil
            out[#out + 1] = (state == "done" and "\u{2713} " or "") .. name .. (on and (": " .. on) or "")
        end
    end
    return out
end

--- The books read lately (Home's own list, newest first), but the one on the first card:
--- { { path, title, by, percent } }, at most HB.BOOKS. Nothing when Home can't say.
function HB.recentBooks(ctx, except)
    local data = ctx and ctx.data
    if not (data and type(data.getBooksForStripPage) == "function") then return {} end
    local ok, list = pcall(data.getBooksForStripPage, data, "recently_read", HB.BOOKS + 1, "default", "gz_board", 0)
    local out = {}
    for _i, b in ipairs(ok and type(list) == "table" and list or {}) do
        if type(b) == "table" and b.path and b.path ~= except and #out < HB.BOOKS then
            local title = b.title or (tostring(b.path):match("([^/]+)%.[^./]*$")) or b.path
            out[#out + 1] = { path = b.path, title = tostring(title), by = b.authors, percent = HB.percent(b.percent_finished or b.percent) }
        end
    end
    return out
end

--- How the house is, from Home Assistant's list as kept (gzreader_homeassistant.lua's
--- rooms and devices): the thermostat (now, the target, heating or cooling), how many
--- lights are on, what's unlocked or open, what's playing; `at` when it was asked. Pure.
function HB.houseStatus(house)
    if type(house) ~= "table" or type(house.rooms) ~= "table" then return nil end
    local HA = require("gzreader_homeassistant")
    local st = { lights = 0, lit = 0, locks = 0, open = {}, at = tonumber(house.at) }
    local function num(v) return tonumber(v) end
    for _i, room in ipairs(house.rooms) do
        for _j, e in ipairs(type(room) == "table" and room.entities or {}) do
            local d, s = e.domain, e.state
            local name = HA.shortName and HA.shortName(e.name or e.id, room.name) or e.name
            if d == "climate" and not st.temp and s ~= "unavailable" then
                st.temp = num(e.cur)
                st.target = s ~= "off" and num(e.target) or nil
                st.action = (e.action == "heating" or e.action == "cooling") and e.action or nil
                st.off = s == "off" or nil
            elseif d == "sensor" and e.dc == "temperature" and not st.sensor then
                st.sensor = num(s)
            elseif d == "light" then
                st.lights = st.lights + 1
                if s == "on" then st.lit = st.lit + 1 end
            elseif d == "lock" then
                st.locks = st.locks + 1
                if s == "unlocked" or s == "open" or s == "jammed" then st.open[#st.open + 1] = T(_("%1 unlocked"), name) end
            elseif d == "binary_sensor" and (e.dc == "door" or e.dc == "garage_door" or e.dc == "window" or e.dc == "opening") and s == "on" then
                st.open[#st.open + 1] = T(_("%1 open"), name)
            elseif d == "cover" and HA.GUARDED_COVERS[e.dc or ""] and (s == "open" or s == "opening") then
                st.open[#st.open + 1] = T(_("%1 open"), name)
            elseif d == "media_player" and s == "playing" and not st.playing then
                st.playing = e.title or name
            end
        end
    end
    st.temp = st.temp or st.sensor
    st.sensor = nil
    return st
end

--- The lines under the house's dial, most important first. Pure.
function HB.houseLines(st, now)
    if not st then return {} end
    local lines = {}
    for _i, w in ipairs(st.open) do lines[#lines + 1] = w end
    if st.locks > 0 and #st.open == 0 then lines[#lines + 1] = st.locks == 1 and _("Locked") or _("All locked") end
    if st.lights > 0 then
        lines[#lines + 1] = st.lit == 0 and _("Lights off") or st.lit == 1 and _("1 light on") or T(_("%1 lights on"), st.lit)
    end
    if st.playing then lines[#lines + 1] = "\u{266A} " .. st.playing end
    -- (kept a while ago: said so)
    if st.at and now and now - st.at >= 15 * 60 then
        local m = math.floor((now - st.at) / 60)
        lines[#lines + 1] = m < 60 and T(_("%1 min ago"), m) or T(_("%1 h ago"), math.floor(m / 60))
    end
    return lines
end

--- What the house card shows, to tell whether it changed. Pure.
function HB.houseSig(st)
    if not st then return "" end
    return table.concat({ tostring(st.temp), tostring(st.target), tostring(st.action), tostring(st.off), st.lit, st.lights, st.locks,
        table.concat(st.open, "|"), tostring(st.playing) }, ";")
end

--- The minute's tick while the board is shown: Home Assistant asked again every HOUSE_EVERY
--- seconds, only while Wi-Fi is on already (the board never turns it on), in the background;
--- the card is drawn again when what it shows changed (Home's refresher, keyed "gz_house").
function HB.houseTick(plugin, now)
    now = now or os.time()
    if HB.house_fetching or (HB.house_asked and now - HB.house_asked < HB.HOUSE_EVERY) then return false end
    local okh, House = pcall(require, "gzreader_house")
    if not okh or not plugin or not pcall(function() assert(House.client(plugin):isConnected()) end) then return false end
    if House.noWifi() then return false end
    local okn, connected = pcall(function() return require("gzreader_net").connected() end)
    if not (okn and connected) then return false end
    HB.house_asked, HB.house_fetching = now, true
    local client = House.client(plugin)
    require("gzreader_async").run(nil, function() return client:fetch() end, function(house, err)
        HB.house_fetching = false
        if not house then
            Log.info("home board: the house not updated:", tostring(err))
            return
        end
        house.at = os.time()
        pcall(require("gzreader_homeassistant").saveCache, house)
        local home = home_api()
        local menu = home and home.getActiveWidgets and home.getActiveWidgets()[1]
        if menu and menu._zen_home_refresh_clock_widgets then pcall(menu._zen_home_refresh_clock_widgets, menu, false, { "gz_house" }) end
    end, "house")
    return true
end

--- The cards that can be taken off the board (a hold on it: HB.editMenu), in the order they lie.
HB.PARTS = {
    { id = "book", label = _("The book you're reading") },
    { id = "calendar", label = _("Calendar") },
    { id = "paper", label = _("Daily paper") },
    { id = "notes", label = _("Notes") },
    { id = "music", label = _("Music") },
    { id = "podcasts", label = _("Podcasts") },
    { id = "house", label = _("House") },
    { id = "recipes", label = _("Recipes") },
    { id = "games", label = _("Game board") },
    { id = "discover", label = _("Discover") },
    { id = "streak", label = _("Streak") },
    { id = "week", label = _("This week") },
    { id = "goal", label = _("Goal") },
    { id = "books", label = _("Also reading") },
    { id = "year", label = _("Year in reading") },
    { id = "quick", label = _("Quick keys") },
}

--- The cards taken off the board: { [id] = true }.
function HB.hidden()
    local gs = rawget(_G, "G_reader_settings")
    local v = gs and gs:readSetting(HB.HIDDEN)
    return type(v) == "table" and v or {}
end

function HB.setHidden(part, hide)
    local gs = rawget(_G, "G_reader_settings")
    if not gs then return end
    local v = {}
    for k, on in pairs(HB.hidden()) do v[k] = on end
    v[part] = hide and true or nil
    gs:saveSetting(HB.HIDDEN, v)
end

--- `things` without the cards taken off the board. The last card is never taken off: with
--- every card off, the book's stays.
function HB.shown(things, hidden)
    hidden = hidden or HB.hidden()
    local out = {}
    for _i, t in ipairs(things) do
        if not hidden[t.id] then out[#out + 1] = t end
    end
    if #out == 0 and things[1] then out[1] = things[1] end
    return out
end

--- The cards this Kindle's board has (from `things`, everything it can show), in the board's order.
function HB.partsOf(things)
    local present = {}
    for _i, t in ipairs(things) do present[t.id] = true end
    local out = {}
    for _i, p in ipairs(HB.PARTS) do if present[p.id] then out[#out + 1] = p end end
    return out
end

--- A hold on the board: "On the board", each card with ✓ when it's there; a tap takes it off or
--- puts it back (only its own button drawn again); Done draws the board again.
function HB.editMenu(things)
    local ButtonDialog = require("ui/widget/buttondialog")
    local UIManager = require("ui/uimanager")
    local parts = HB.partsOf(things)
    local hidden = {}
    for k, v in pairs(HB.hidden()) do hidden[k] = v end
    local changed = false
    local function text(p) return (hidden[p.id] and "" or "\u{2713} ") .. p.label end
    local function redraw()
        if not changed then return end
        local home = home_api()
        if home and home.rebuildActive then pcall(home.rebuildActive) end
    end
    local dialog
    local rows, row = {}, {}
    for i, p in ipairs(parts) do
        local bid = "gz_board_" .. p.id
        row[#row + 1] = { id = bid, text = text(p), callback = function()
            hidden[p.id] = not hidden[p.id] or nil
            HB.setHidden(p.id, hidden[p.id])
            changed = true
            Log.info("home board:", p.id, hidden[p.id] and "taken off" or "put back")
            local btn = dialog and dialog:getButtonById(bid)
            if btn then
                btn:setText(text(p), btn.width)
                UIManager:setDirty(dialog, function() return "ui", btn.dimen end)
            end
        end }
        if #row == 2 or i == #parts then rows[#rows + 1] = row; row = {} end
    end
    rows[#rows + 1] = { { text = _("Done"), callback = function() UIManager:close(dialog); redraw() end } }
    dialog = ButtonDialog:new{ title = _("On the board"), title_align = "center", buttons = rows, tap_close_callback = redraw }
    UIManager:show(dialog)
    return dialog
end

--- A mark of what the board is drawn from (when the notes', the calendar's and the
--- paper's files were last written): the board is drawn again when it changes.
function HB.signature()
    local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    if not ok_lfs then return "" end
    local parts = {}
    for i, path in ipairs({
        function() return require("gzreader_memos").cachePath() end,
        function() return require("gzreader_caldav").cachePath() end,
        function() return require("gzreader_daily").cachePath() end,
    }) do
        local ok, p = pcall(path)
        parts[i] = tostring(ok and type(p) == "string" and lfs.attributes(p, "modification") or 0)
    end
    return table.concat(parts, ":")
end

---------------------------------------------------------------- where each goes

--- The small tiles (a name and a figure) and the wide cards, in the order they lie.
HB.SMALL = { "streak", "week", "goal", "house", "recipes", "games", "quick" }
HB.WIDE = { "books", "music", "podcasts", "calendar", "paper", "notes", "discover", "year" }
HB.TOP_TILES = 4 -- small tiles beside the book (two by two); more lie in a row at the board's foot

--- Where the cards go on a w x h board (pure). `ids`: the cards there are (HB.things' ids,
--- in any order); `s`: one scaled pixel's worth (S(1); 1 in tests).
--- → { [id] = { x, y, w, h, row, col }, greet = the greeting's place }: the greeting; the book
--- with up to four small tiles beside it; the wide cards two to a row; any more small tiles in
--- a row at the foot. A card that isn't there leaves no hole: the rest close up.
function HB.layout(ids, w, h, s)
    s = s or 1
    local has = {}
    for _i, id in ipairs(ids or {}) do has[id] = true end
    local out = {}
    if next(has) == nil then return out end
    local m, gap = math.floor(12 * s), math.floor(10 * s)
    local small, wide = {}, {}
    for _i, id in ipairs(HB.SMALL) do if has[id] then small[#small + 1] = id end end
    for _i, id in ipairs(HB.WIDE) do if has[id] then wide[#wide + 1] = id end end
    local beside = has.book and math.min(HB.TOP_TILES, #small) or 0
    local foot = #small - beside
    local wide_rows = math.ceil(#wide / 2)
    local greet = math.floor(52 * s)
    out.greet = { x = m, y = math.floor(m / 2), w = w - 2 * m, h = greet }
    -- how tall each band is: by weight, none taller than its share of the screen
    local top_w, wide_w, foot_w = has.book and 1.6 or 0, 1, 0.42
    local bands = (has.book and 1 or 0) + wide_rows + (foot > 0 and 1 or 0)
    local total = top_w + wide_rows * wide_w + (foot > 0 and foot_w or 0)
    local room = h - out.greet.y - greet - m - bands * gap
    local function tall(weight, cap) return math.min(math.floor(h * cap), math.floor(room * weight / total)) end
    local y = out.greet.y + greet + gap
    local half = math.floor((w - 2 * m - gap) / 2)
    local row = 0
    if has.book then
        local bh = tall(top_w, 0.36)
        row = row + 1
        out.book = { x = m, y = y, w = beside > 0 and half or w - 2 * m, h = bh, row = row, col = 1 }
        if beside > 0 then
            local tx, tw = m + half + gap, w - m - (m + half + gap)
            local cols = beside > 2 and 2 or 1
            local rows = beside > 1 and 2 or 1
            local cw, ch = math.floor((tw - (cols - 1) * gap) / cols), math.floor((bh - (rows - 1) * gap) / rows)
            for i = 1, beside do
                local r, c = cols == 1 and i or math.ceil(i / 2), cols == 1 and 1 or (i - 1) % 2 + 1
                local last_alone = beside == 3 and i == 3 -- (three: the third across both columns)
                out[small[i]] = { x = tx + (c - 1) * (cw + gap), y = y + (r - 1) * (ch + gap),
                    w = (last_alone or c == cols) and (last_alone and tw or (tx + tw - (tx + (c - 1) * (cw + gap)))) or cw,
                    h = r == rows and (bh - (r - 1) * (ch + gap)) or ch, row = row + r - 1, col = c + 1 }
            end
            row = row + rows - 1
        end
        y = y + bh + gap
    end
    for r = 1, wide_rows do
        local bh = tall(wide_w, 0.3)
        row = row + 1
        local a, b = wide[2 * r - 1], wide[2 * r]
        out[a] = { x = m, y = y, w = b and half or w - 2 * m, h = bh, row = row, col = 1 }
        if b then out[b] = { x = m + half + gap, y = y, w = w - m - (m + half + gap), h = bh, row = row, col = 2 } end
        y = y + bh + gap
    end
    if foot > 0 then
        local bh = tall(foot_w, 0.12)
        row = row + 1
        local cw = math.floor((w - 2 * m - (foot - 1) * gap) / foot)
        for i = 1, foot do
            local x = m + (i - 1) * (cw + gap)
            out[small[beside + i]] = { x = x, y = y, w = i == foot and (w - m - x) or cw, h = bh, row = row, col = i }
        end
    end
    return out
end

--- The greeting for the hour ("Good morning"…). Pure.
local function greetingByHour(hour)
    hour = tonumber(hour) or 12
    if hour < 5 then return _("Good night") end
    if hour < 12 then return _("Good morning") end
    if hour < 18 then return _("Good afternoon") end
    return _("Good evening")
end

function HB.greeting(hour, plugin)
    local greeting = greetingByHour(hour)
    local hub = plugin and plugin.store and plugin.store.hub
    if type(hub) ~= "table" or not hub.server or not hub.token or type(hub.owner) ~= "string" then return greeting end
    -- The hub falls back to a login name. Keep email addresses off Home.
    local first = hub.owner:match("[^%s%c]+")
    if not first or first:find("@", 1, true) then return greeting end
    return T(_("%1, %2"), greeting, first)
end

---------------------------------------------------------------- the drawing

local Page = InputContainer:extend{ w = 0, h = 0, things = nil, places = nil, menu = nil }

function Page:getSize() return Geom:new{ w = self.w, h = self.h } end

local WHITE, BLACK = Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK
local function grey(v) return Blitbuffer.gray(v) end
local EDGE, SOFT, TRACK, FAINT = grey(0.55), grey(0.65), grey(0.25), grey(0.08)

--- Colour screens (Kindle Colorsoft, Scribe Colorsoft): each card's own colour, for its picture and
--- its drawing (the streak's dots, the week's bars, a track's done part, the calendar's band, a
--- quick key that's on). Strong ones: colour e-ink is pale. Grey screens draw as they always did.
HB.TINTS = { streak = "#D9541E", week = "#2A66B0", goal = "#2E8B57", house = "#B07A12", recipes = "#C2452D", games = "#7B4FB3",
    books = "#2A66B0", calendar = "#C62828", paper = "#5B6770", notes = "#B07A12", discover = "#12808A", music = "#B03A8C",
    podcasts = "#7B4FB3", year = "#2E7D32", quick = "#2A66B0",
    quote = "#5B6770" } -- (quote: the end of a book's highlight, gzreader_endboard.lua)
--- The year's squares, lightest to darkest (a day not read stays the faint grey).
HB.HEAT = { "#BFE3BF", "#7CC47F", "#3C9A43", "#17591C" }

--- Card `id`'s colour to paint with (Blitbuffer.ColorRGB32), or nil on a grey screen.
function HB.tint(id)
    local hex = HB.TINTS[id]
    return hex and require("gzreader_colour").of(hex) or nil
end
--- The colour of a square of the year at `level` (1-4); nil on a grey screen or for a day not read.
function HB.heat(level)
    local hex = HB.HEAT[level]
    return hex and require("gzreader_colour").of(hex) or nil
end

--- A filled rounded box: in colour `rgb` where the screen has colour, else in the grey `fill`.
local function box(bb, x, y, w, h, fill, r, rgb)
    if rgb and bb.paintRoundedRectRGB32 then
        bb:paintRoundedRectRGB32(x, y, w, h, rgb, r or 0)
    elseif rgb and (r or 0) == 0 and bb.paintRectRGB32 then
        bb:paintRectRGB32(x, y, w, h, rgb)
    else
        bb:paintRoundedRect(x, y, w, h, fill, r or 0)
    end
end

--- One line of words at (x, y), no wider than `max_w`; → its height, its width.
local function words(bb, str, face, x, y, max_w, opts)
    if max_w < S(8) or not str or str == "" then return 0, 0 end
    opts = opts or {}
    local TextWidget = require("ui/widget/textwidget")
    local t = TextWidget:new{ text = str, face = face, bold = opts.bold, max_width = max_w, fgcolor = opts.color }
    local sz = t:getSize()
    local tx = opts.centre and (x + math.floor((max_w - sz.w) / 2)) or opts.right and (x + max_w - sz.w) or x
    t:paintTo(bb, tx, y)
    t:free()
    return sz.h, sz.w
end

--- Words wrapped in a box max_w x max_h at (x, y), cut off with an ellipsis; → its height.
local function para(bb, str, face, x, y, max_w, max_h, opts)
    if max_w < S(20) or max_h < S(10) or not str or str == "" then return 0 end
    opts = opts or {}
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local args = { text = str, face = face, bold = opts.bold, width = max_w, bgcolor = opts.bg or WHITE, fgcolor = opts.color or BLACK,
        alignment = opts.centre and "center" or "left" }
    local t = TextBoxWidget:new(args)
    local line = t:getLineHeight()
    if t:getSize().h > max_h then
        t:free()
        args.height, args.height_adjust, args.height_overflow_show_ellipsis = math.max(1, math.floor(max_h / line)) * line, true, true
        t = TextBoxWidget:new(args)
    end
    local hgt = t:getSize().h
    t:paintTo(bb, x, y)
    t:free()
    return hgt
end

local function face(size, serif) return Font:getFace(serif and "infofont" or "cfont", size) end

local function line_w() return math.max(1, S(1.5)) end

local function radius() return S(12) end

local function pad() return S(11) end

--- A card: white, rounded, a thin line round it (or filled: the book's black one, the paper's grey one).
local function card(bb, x, y, w, h, fill)
    if fill then
        bb:paintRoundedRect(x, y, w, h, fill, radius())
    else
        bb:paintRoundedRect(x, y, w, h, WHITE, radius())
        bb:paintBorder(x, y, w, h, line_w(), EDGE, radius())
    end
end

local root = (debug.getinfo(1, "S").source or ""):match("^@(.*)/[^/]+$") or "plugins/gzreader.koplugin"
HB.ICONS = { streak = "streak", week = "week", goal = "goal", house = "house", recipes = "recipes", games = "games", books = "books",
    calendar = "calendar", paper = "paper", notes = "notes", discover = "discover", music = "music", podcasts = "podcasts",
    year = "year", quick = "quick" }

--- A card's little picture (icons/board/<name>.svg; a quick key's: icons/panel/), `size` square at
--- (x, y); `white`: white on black (on a filled disc); `rgb`: in that colour (a colour screen).
--- Nothing when it can't be drawn.
local function icon(bb, name, x, y, size, white, dir, rgb)
    if not name or size < S(8) then return false end
    return (pcall(function()
        -- (a whole path: another plugin's picture, e.g. ZenOS's for the end of a book's keys)
        local file = tostring(name):sub(1, 1) == "/" and tostring(name) or root .. "/icons/" .. (dir or "board") .. "/" .. tostring(name) .. ".svg"
        local w = require("ui/widget/iconwidget"):new{ file = file, width = size, height = size, alpha = true }
        if (rgb or (white and require("gzreader_colour").enabled())) and bb.colorblitFromRGB32 then
            -- (the picture as a mask, white where it's drawn, then laid down in the colour)
            local mask = Blitbuffer.new(size, size, Blitbuffer.TYPE_BB8)
            mask:fill(WHITE)
            w:paintTo(mask, 0, 0)
            mask:invertRect(0, 0, size, size)
            bb:colorblitFromRGB32(mask, x, y, 0, 0, size, size, white and Blitbuffer.ColorRGB32(0xFF, 0xFF, 0xFF, 0xFF) or rgb)
            mask:free()
        else
            if white then bb:paintRect(x, y, size, size, WHITE) end
            w:paintTo(bb, x, y)
            if white then bb:invertRect(x, y, size, size) end
        end
        w:free()
    end))
end

--- A card's heading: its picture and its name in bold at the top left, a few quiet words at the top
--- right; → its height.
local function heading(bb, x, y, w, name, right, color, ic)
    local p = pad()
    local used = 0
    if right and right ~= "" then
        local _h, rw = words(bb, right, face(12), x + p, y + p + S(1), w - 2 * p, { right = true, color = color or SOFT }) -- luacheck: ignore
        used = (rw or 0) + S(8)
    end
    local lead = 0
    if ic and w - 2 * p - used > S(90) and icon(bb, ic, x + p - S(1), y + p - S(1), S(18), false, nil, HB.tint(ic)) then lead = S(23) end
    local hh = words(bb, name, face(14), x + p + lead, y + p - S(1), w - 2 * p - used - lead, { bold = true, color = color })
    return p + hh + S(4)
end

--- How far: a rounded track, its done part dark (`on`/`off`: its colours).
local function bar(bb, x, y, w, share, on, off, rgb)
    local bh = math.max(3, S(5))
    bb:paintRoundedRect(x, y, w, bh, off or TRACK, math.floor(bh / 2))
    local done = math.floor(w * math.max(0, math.min(1, share or 0)))
    if done >= bh then box(bb, x, y, done, bh, on or BLACK, math.floor(bh / 2), rgb) end
    return bh
end

local function share_of(percent) return (tonumber(tostring(percent or ""):match("%d+")) or 0) / 100 end

local function key_hints()
    local gs = rawget(_G, "G_reader_settings")
    return Device:hasKeyboard() and not Device:isTouchDevice() and gs and gs:nilOrTrue("gzreader_tab_key_hints")
end

--- A card's letter key (Kindle Keyboard) in a square at its place's top left.
function Page:badge(bb, x, y, t)
    local tg = t and t.target
    if not (tg and tg.shortcut and key_hints()) then return end
    local side = S(20)
    pcall(function()
        local key = require("ui/widget/menu").getItemShortCutIcon(nil, Geom:new{ w = side, h = side }, tg.shortcut, "square")
        bb:paintRect(x, y, side, side, WHITE)
        key:paintTo(bb, x, y)
        if key.free then key:free() end
    end)
end

--- A size that fits `max_w` x `max_h` and keeps the shape of `cw` x `ch` (pure).
function HB.fitInto(cw, ch, max_w, max_h)
    if not (cw and ch and cw > 0 and ch > 0 and max_w > 0 and max_h > 0) then return nil end
    local k = math.min(max_w / cw, max_h / ch)
    return math.max(1, math.floor(cw * k)), math.max(1, math.floor(ch * k))
end

HB.COVERS_KEPT = 8 -- (small pictures kept between redraws: the book you're reading, the ones read lately)

--- A book on the Kindle's own cover, made to fit `max_w` x `max_h`: from the covers KOReader keeps
--- of the books it has listed (nothing is opened here). Kept small between redraws (HB.covers, by
--- file and size; the oldest let go). nil when it has none yet: one not listed yet is asked for
--- in the background, and the board is drawn again when it has come.
function HB.bookCover(path, max_w, max_h)
    if type(path) ~= "string" or max_w < 8 or max_h < 8 then return nil end
    HB.covers = HB.covers or { list = {} }
    local key = path .. "|" .. max_w .. "x" .. max_h
    for _i, c in ipairs(HB.covers.list) do if c.key == key then return c.bb or nil end end
    local bb
    local ok, err = pcall(function()
        local BIM = require("bookinfomanager")
        local info = BIM:getBookInfo(path, true)
        if not info or not info.cover_fetched then
            -- (not listed yet: asked for once, then the board again)
            if not HB.covers.asked and not BIM:isExtractingInBackground() then
                HB.covers.asked = true
                BIM:extractInBackground({ { filepath = path, cover_specs = { max_cover_w = S(300), max_cover_h = S(450) } } })
                require("ui/uimanager"):scheduleIn(6, function() HB.covers.asked = nil; HB.dropCover(path); HB.again() end)
            end
            return
        end
        local src = info.has_cover and not info.ignore_cover and info.cover_bb
        if not src then return end
        local w, h = HB.fitInto(src:getWidth(), src:getHeight(), max_w, max_h)
        bb = require("ui/renderimage"):scaleBlitBuffer(src, w, h, true) -- (`src` was made for us: let go once scaled)
    end)
    if not ok then Log.warn("home board: a book's cover:", tostring(err)) end
    -- (kept even when there's none, so it isn't asked at every redraw)
    table.insert(HB.covers.list, { key = key, path = path, bb = bb or false })
    while #HB.covers.list > HB.COVERS_KEPT do
        local old = table.remove(HB.covers.list, 1)
        if old.bb then old.bb:free() end
    end
    return bb
end

--- Lets go of the covers kept for `path` (or of all of them).
function HB.dropCover(path)
    local list = HB.covers and HB.covers.list or {}
    for i = #list, 1, -1 do
        if not path or list[i].path == path then
            if list[i].bb then list[i].bb:free() end
            table.remove(list, i)
        end
    end
end

function Page:coverFor(t, max_w, max_h)
    if max_w < S(30) or max_h < S(40) then return nil end
    -- (Home has no picture of it: the book's own)
    if not t.cover then return t.path and HB.bookCover(t.path, max_w, max_h) or nil end
    local key = max_w .. "x" .. max_h
    if self.cover and self.cover.key == key then return self.cover.bb end
    self:freeCover()
    local ok, small = pcall(function()
        local cw, ch = t.cover:getWidth(), t.cover:getHeight()
        local k = math.min(max_w / cw, max_h / ch)
        return require("ui/renderimage"):scaleBlitBuffer(t.cover, math.max(1, math.floor(cw * k)), math.max(1, math.floor(ch * k)))
    end)
    if not (ok and small) then return nil end
    self.cover = { key = key, bb = small }
    return small
end

function Page:freeCover()
    if self.cover and self.cover.bb then self.cover.bb:free() end
    self.cover = nil
end

function Page:onCloseWidget() self:freeCover() end
function Page:free() self:freeCover() end

--- A part of a card that opens something of its own (a book of the list, a note, ＋): remembered for the tap.
local function hit(t, x, y, w, h, open)
    t.hits = t.hits or {}
    t.hits[#t.hits + 1] = { x = x, y = y, w = w, h = h, open = open }
end

--- The greeting over the board: "Good afternoon", the day under it.
function Page:paintGreeting(bb, x, y, w, h)
    local now = os.time()
    local gh = words(bb, HB.greeting(os.date("%H", now), plugin_of()), face(21), x, y, w, { bold = true })
    if h - gh > S(12) then
        words(bb, os.date("%A, ", now) .. tostring(tonumber(os.date("%d", now))) .. os.date(" %B", now), face(13), x, y + gh - S(2), w, { color = SOFT })
    end
end

--- The book you're reading: the black card. Its cover, "Continue reading", its name, how far, Resume.
function Page:paintBook(bb, x, y, w, h, t)
    card(bb, x, y, w, h, BLACK)
    local p = S(13)
    local tx, tw = x + p, w - 2 * p
    local cover = self:coverFor(t, math.floor(w * 0.36), h - 2 * p)
    if cover then
        local cy = y + math.floor((h - cover:getHeight()) / 2)
        bb:blitFrom(cover, x + p, cy, 0, 0, cover:getWidth(), cover:getHeight())
        tx = x + p + cover:getWidth() + S(11)
        tw = x + w - p - tx
    end
    local reading = t.percent ~= nil
    -- a round key at the right: play (go on reading), or the way to the books
    local r = math.max(S(14), math.min(S(26), math.floor(h * 0.16), math.floor(tw * 0.14)))
    local kx, ky = x + w - p - r, y + math.floor(h / 2)
    bb:paintCircle(kx, ky, r, WHITE)
    local g = math.max(4, math.floor(r * 0.42))
    for i = -g, g do -- (a triangle, a line at a time)
        local len = math.floor((g - math.abs(i)) * 1.15)
        if len > 0 then bb:paintRect(kx - math.floor(g / 2) + 1, ky + i, len, 1, BLACK) end
    end
    tw = kx - r - S(10) - tx
    -- beside it: what this is, the book's name, who wrote it, how far
    local ty = y + p - S(2)
    ty = ty + words(bb, reading and _("Continue reading") or _("Start reading"), face(12), tx, ty, tw, { bold = true, color = grey(0.3) }) + S(2)
    local below = reading and S(30) or 0
    local left = y + h - p - below - ty
    local th = para(bb, t.title, face(16), tx, ty, tw, math.min(left, S(70)), { bold = true, color = WHITE, bg = BLACK })
    ty = ty + th
    if t.by and y + h - p - below - ty >= S(18) then
        words(bb, t.by, face(13), tx, ty, tw, { color = grey(0.3) })
    end
    if reading then
        -- (how far: a track along the foot, the percentage at its end)
        local _h, pw = words(bb, t.percent, face(12), tx, y + h - p - S(17), tw, { bold = true, color = WHITE, right = true }) -- luacheck: ignore
        bar(bb, tx, y + h - p - S(10), tw - (pw or 0) - S(8), share_of(t.percent), WHITE, grey(0.7))
    end
end

--- A small tile: its name, its figure large, a few quiet words; `more(bx, by, bw, bh)` draws in what room is left
--- (dots, bars, a track). A short tile (the board's foot): its name and its figure on one line.
local function tile(bb, x, y, w, h, name, figure, under, more, ic)
    card(bb, x, y, w, h)
    local p = pad()
    if h < S(58) then
        -- (its picture before its name)
        local lead = (ic and w > S(120) and icon(bb, ic, x + p, y + math.floor((h - S(18)) / 2), S(18), false, nil, HB.tint(ic))) and S(24) or 0
        local _h, fw = words(bb, figure, face(15), x + p, y + math.floor((h - S(20)) / 2), w - 2 * p, { bold = true, right = true }) -- luacheck: ignore
        words(bb, name, face(13), x + p + lead, y + math.floor((h - S(18)) / 2), w - 2 * p - lead - (fw or 0) - S(8), { bold = true })
        return
    end
    -- (its picture at the top right)
    local side = (ic and w > S(96) and icon(bb, ic, x + w - p - S(18), y + p - S(2), S(18), false, nil, HB.tint(ic))) and S(22) or 0
    local ty = y + p - S(2)
    ty = ty + words(bb, name, face(13), x + p, ty, w - 2 * p - side, { bold = true })
    local big = h >= S(84) and 20 or 17
    local fh, fw = words(bb, figure, face(big), x + p, ty, w - 2 * p, { bold = true })
    local uw = 0
    if under and under ~= "" and w - 2 * p - fw > S(34) then
        local _h, used = words(bb, under, face(12), x + p + fw + S(5), ty + fh - S(19), w - 2 * p - fw - S(5), { color = SOFT }) -- luacheck: ignore
        uw = (used or 0) + S(5)
    end
    local left = y + h - p - (ty + fh + S(3))
    if not more then return end
    if left >= S(8) then
        more(x + p, ty + fh + S(3), w - 2 * p, left)
    else
        -- (a tile too short for its drawing under the figure: beside it)
        local rx = x + p + fw + uw + S(10)
        if x + w - p - rx >= S(40) and fh >= S(18) then more(rx, ty + S(5), x + w - p - rx, fh - S(10)) end
    end
end

--- The streak: its days, and a dot for each of the last seven (filled: read).
function Page:paintStreak(bb, x, y, w, h, t)
    local days = t.days or 0
    tile(bb, x, y, w, h, _("Streak"), tostring(days), days == 1 and _("day") or _("days"), function(bx, by, bw, bh)
        local r = math.max(2, math.min(S(4), math.floor(bw / 28)))
        local step = math.floor(bw / 7)
        local cy = by + bh - r - 1
        for i = 1, 7 do
            local cx = bx + (i - 1) * step + r
            if i <= days then bb:paintCircle(cx, cy, r, HB.tint("streak") or BLACK) else bb:paintCircle(cx, cy, r, EDGE, math.max(1, S(1.5))) end
        end
    end, HB.ICONS.streak)
end

--- This week: its time, and a bar for each day so far.
function Page:paintWeek(bb, x, y, w, h, t)
    tile(bb, x, y, w, h, t.label, HB.shortTime(t.seconds), nil, function(bx, by, bw, bh)
        local days = t.days or {}
        local most = 1
        for _i, mins in ipairs(days) do most = math.max(most, mins) end
        local slot = math.floor(bw / 7)
        local base = by + bh - math.max(1, S(1))
        for i = 1, 7 do
            local mins = days[i]
            local cx, cw = bx + (i - 1) * slot, math.max(2, math.floor(slot * 0.62))
            if mins and mins > 0 then
                local hgt = math.max(S(2), math.floor((bh - S(2)) * mins / most))
                box(bb, cx, base - hgt, cw, hgt, BLACK, 0, HB.tint("week"))
            else
                bb:paintRect(cx, base - math.max(1, S(1)), cw, math.max(1, S(2)), mins and BLACK or TRACK)
            end
        end
    end, HB.ICONS.week)
end

--- The year's goal: books finished of how many, a track.
function Page:paintGoal(bb, x, y, w, h, t)
    local name = t.year and T(_("%1 goal"), t.year) or t.label
    tile(bb, x, y, w, h, name, tostring(t.done or 0), T(_("of %1 books"), tostring(t.of or "?")), function(bx, by, bw, bh)
        bar(bb, bx, by + bh - S(6), bw, t.of and t.of > 0 and (t.done or 0) / t.of or 0, nil, nil, HB.tint("goal"))
    end, HB.ICONS.goal)
end

--- The house: its temperature, and what it says (a door open, heating…).
function Page:paintHouse(bb, x, y, w, h, t)
    local st = t.status
    local says = HB.houseLines(st, os.time())[1]
    if st and #st.open == 0 then says = st.action == "heating" and _("Heating") or st.action == "cooling" and _("Cooling") or st.off and _("Off") or says end
    local temp = st and st.temp and (require("gzreader_homeassistant").fmt(st.temp) .. "\u{00B0}") or "\u{2302}"
    tile(bb, x, y, w, h, t.label, temp, nil, function(bx, by, bw, bh)
        if says and bh >= S(14) then words(bb, says, face(12), bx, by + bh - S(16), bw, { color = SOFT }) end
    end, HB.ICONS.house)
end

--- The recipe box: how many recipes.
function Page:paintRecipes(bb, x, y, w, h, t)
    local count = t.foot and t.foot:match("%d+") or nil
    tile(bb, x, y, w, h, t.label, count or "\u{203A}", count and _("recipes") or nil, function(bx, by, bw, bh)
        if t.names and t.names[1] and bh >= S(14) then words(bb, t.names[1], face(12), bx, by + bh - S(16), bw, { color = SOFT }) end
    end, HB.ICONS.recipes)
end

--- The game board: how many games are in play.
function Page:paintGames(bb, x, y, w, h, t)
    local n = #(t.lines or {})
    tile(bb, x, y, w, h, _("Games"), n > 0 and tostring(n) or "\u{203A}", n > 0 and _("in play") or nil, function(bx, by, bw, bh)
        if t.lines and t.lines[1] and bh >= S(14) then words(bb, t.lines[1], face(12), bx, by + bh - S(16), bw, { color = SOFT }) end
    end, HB.ICONS.games)
end

--- Also reading: the books read lately, each its name and how far; a tap on one opens it.
function Page:paintBooks(bb, x, y, w, h, t)
    t.hits = nil
    card(bb, x, y, w, h)
    local p = pad()
    local ty = y + heading(bb, x, y, w, _("Also reading"), _("All") .. " \u{203A}", nil, HB.ICONS.books)
    -- (each with its cover at the left, when the card is wide enough to spare the room)
    local row_h = S(46)
    local n = math.min(#t.books, math.max(1, math.floor((y + h - S(6) - ty) / row_h)))
    local cover_w = w >= S(220) and S(28) or 0
    for i = 1, n do
        local b = t.books[i]
        local ry = ty + (i - 1) * row_h
        local lx, lw = x + p, w - 2 * p
        if cover_w > 0 then
            local cover = HB.bookCover(b.path, cover_w, row_h - S(6))
            if cover then
                bb:blitFrom(cover, lx + math.floor((cover_w - cover:getWidth()) / 2), ry + math.floor((row_h - S(6) - cover:getHeight()) / 2), 0, 0, cover:getWidth(), cover:getHeight())
            else
                -- (none: a plain book)
                bb:paintRect(lx, ry, cover_w, row_h - S(6), FAINT)
                bb:paintBorder(lx, ry, cover_w, row_h - S(6), math.max(1, S(1)), EDGE)
            end
            lx, lw = lx + cover_w + S(9), lw - cover_w - S(9)
        end
        words(bb, b.title, face(13), lx, ry + S(2), lw, { bold = true })
        local pct_w = 0
        if b.percent then
            local _h, used = words(bb, b.percent, face(11), lx, ry + S(22), lw, { right = true, color = SOFT }) -- luacheck: ignore
            pct_w = (used or 0) + S(8)
        end
        bar(bb, lx, ry + S(27), lw - pct_w, share_of(b.percent), nil, nil, HB.tint("books"))
        local path = b.path
        hit(t, x, ry, w, row_h, function() if self.open_book then self.open_book(path) end end)
    end
end

--- The calendar: the day as a leaf of a tear-off calendar (the weekday on its black band, the date
--- large), and what's coming up beside it.
function Page:paintCalendar(bb, x, y, w, h, t)
    card(bb, x, y, w, h)
    local p = pad()
    local ty = y + heading(bb, x, y, w, t.label, tostring(t.month), nil, HB.ICONS.calendar)
    local lx, lw = x + p, w - 2 * p
    local room = y + h - p - ty
    if room >= S(38) and w >= S(190) then
        local side = math.min(S(64), room)
        local band = math.floor(side * 0.32)
        box(bb, lx, ty, side, side, BLACK, S(7), HB.tint("calendar")) -- (the band, and the leaf's edge)
        bb:paintRoundedRect(lx + line_w(), ty + band, side - 2 * line_w(), side - band - line_w(), WHITE, S(5))
        bb:paintRect(lx + line_w(), ty + band, side - 2 * line_w(), S(5), WHITE) -- (square where the band meets the leaf)
        words(bb, tostring(t.weekday):sub(1, 3):upper(), face(10), lx, ty + math.floor((band - S(13)) / 2), side, { bold = true, color = WHITE, centre = true })
        local big = side >= S(60) and 22 or side >= S(46) and 17 or 14
        words(bb, tostring(t.day), face(big), lx, ty + band + math.floor((side - band - S(big + 8)) / 2), side, { bold = true, centre = true })
        lx, lw = lx + side + S(10), lw - side - S(10)
    end
    local row_h = S(22)
    if #t.lines == 0 then
        words(bb, _("Nothing coming up"), face(13), lx, ty, lw, { color = SOFT })
        return
    end
    for i = 1, math.min(#t.lines, math.max(1, math.floor((y + h - S(6) - ty) / row_h))) do
        local ry = ty + (i - 1) * row_h
        local own = type(t.dots) == "table" and type(t.dots[i]) == "string" and require("gzreader_colour").of(t.dots[i]) or nil
        bb:paintCircle(lx + S(4), ry + S(10), own and S(4) or S(3), own or (i == 1 and (HB.tint("calendar") or BLACK) or EDGE))
        words(bb, t.lines[i], face(13), lx + S(14), ry, lw - S(14), { bold = i == 1 })
    end
end

--- The paper: the grey card. Its headline in the paper's own letters, how many stories.
function Page:paintPaper(bb, x, y, w, h, t)
    card(bb, x, y, w, h, FAINT)
    local p = pad()
    local ty = y + heading(bb, x, y, w, t.label, t.foot, nil, HB.ICONS.paper)
    para(bb, t.headline, face(15, true), x + p, ty, w - 2 * p, y + h - p - ty, { bold = true, bg = FAINT })
end

--- The round keys at the Notes card's top right (pure): a letter T writes a new note, a pencil
--- starts a new drawing (where the Kindle can draw). Left to right.
function HB.noteKeys(actions)
    local keys = {}
    for _i, a in ipairs(actions or {}) do
        if a.id == "write" then keys[#keys + 1] = { id = "write", icon = "text", open = a.open }
        elseif a.id == "draw" then keys[#keys + 1] = { id = "draw", icon = "draw", open = a.open } end
    end
    return keys
end

--- Notes: the latest, a line each (a tap opens one); at the top right a T writes a new note and a
--- pencil starts a new drawing (was one ＋ that wrote a note).
function Page:paintNotes(bb, x, y, w, h, t)
    t.hits = nil
    card(bb, x, y, w, h)
    local p = pad()
    local keys = HB.noteKeys(t.actions)
    local side, gap = S(26), S(8)
    local keys_w = #keys > 0 and (#keys * side + (#keys - 1) * gap) or 0
    local count = t.foot and t.foot:match("%d+") or nil
    local ty = y + heading(bb, x, y, w - keys_w - (keys_w > 0 and S(4) or 0), t.label, count, nil, HB.ICONS.notes)
    local kx = x + w - p - keys_w
    for i, key in ipairs(keys) do
        local r = math.floor(side / 2)
        local cx, cy = kx + (i - 1) * (side + gap) + r, y + p + r - S(4)
        bb:paintCircle(cx, cy, r, BLACK)
        local ic = S(14)
        if not icon(bb, key.icon, cx - math.floor(ic / 2), cy - math.floor(ic / 2), ic, true) then
            -- (the picture couldn't be drawn: a plain white bar, so the key still shows)
            bb:paintRect(cx - S(5), cy - 1, S(10), math.max(2, S(2)), WHITE)
        end
        -- each key's own touch area: half the gap on each side, down to the first line
        hit(t, cx - r - math.floor(gap / 2), y, side + gap, side + p + S(6), key.open)
    end
    local row_h = S(22)
    if t.locked then
        words(bb, _("Locked with your passcode. Tap to open Notes."), face(13), x + p, ty, w - 2 * p, { color = SOFT })
        return
    end
    if #t.notes == 0 then
        words(bb, _("Your notes show up here."), face(13), x + p, ty, w - 2 * p, { color = SOFT })
        return
    end
    for i = 1, math.min(#t.notes, math.max(1, math.floor((y + h - S(6) - ty) / row_h))) do
        local ry = ty + (i - 1) * row_h
        if i > 1 then bb:paintRect(x + p, ry - S(2), w - 2 * p, 1, TRACK) end
        words(bb, t.notes[i].text, face(13), x + p, ry, w - 2 * p)
        hit(t, x, ry, w, row_h, t.notes[i].open)
    end
end

--- Discover: books of your BookOrbit library side by side, each a small cover with its name; a tap opens its page.
function Page:paintDiscover(bb, x, y, w, h, t)
    t.hits = nil
    card(bb, x, y, w, h)
    local p = pad()
    local ty = y + heading(bb, x, y, w, t.label, t.all and (_("All") .. " \u{203A}") or nil, nil, HB.ICONS.discover)
    -- (the title: every book of it, as a list)
    if t.all then hit(t, x, y, w, ty - y, t.all) end
    local ch = y + h - p - ty
    if ch < S(34) then
        words(bb, t.title, face(13), x + p, ty - S(2), w - 2 * p)
        return
    end
    local picks = t.picks or { { title = t.title, by = t.by, open = t.open } }
    local cw = math.max(S(48), math.floor(ch * 0.68))
    local gap = S(8)
    local n = math.max(1, math.min(#picks, math.floor((w - 2 * p + gap) / (cw + gap))))
    cw = math.min(math.floor((w - 2 * p - (n - 1) * gap) / n), math.floor(ch * 1.6))
    local fills = { FAINT, WHITE, grey(0.16), WHITE }
    for i = 1, n do
        local cx = x + p + (i - 1) * (cw + gap)
        local fill = fills[(i - 1) % #fills + 1]
        -- (its cover when the lists have it; else its name on a plain book)
        local drawn = picks[i].id ~= nil and pcall(function()
            local Covers = require("gzreader_covers")
            assert(Covers.state(picks[i].id) == "have")
            local img = assert(Covers.image(picks[i].id, nil, cw, ch))
            local iw, ih = img:getWidth(), img:getHeight()
            bb:blitFrom(img, cx + math.floor((cw - iw) / 2), ty + math.floor((ch - ih) / 2), 0, 0, iw, ih)
            bb:paintBorder(cx + math.floor((cw - iw) / 2), ty + math.floor((ch - ih) / 2), iw, ih, math.max(1, S(1)), EDGE)
        end)
        if drawn then
            hit(t, cx - math.floor(gap / 2), ty, cw + gap, ch, picks[i].open)
            goto continue
        end
        bb:paintRect(cx, ty, cw, ch, fill)
        bb:paintBorder(cx, ty, cw, ch, math.max(1, S(1)), EDGE)
        bb:paintRect(cx + S(4), ty, math.max(1, S(1)), ch, EDGE) -- (its spine)
        local used = para(bb, picks[i].title, face(12, true), cx + S(9), ty + S(5), cw - S(13), ch - S(10), { bold = true, bg = fill })
        if picks[i].by and ch - used - S(12) >= S(15) then
            words(bb, picks[i].by, face(10), cx + S(9), ty + ch - S(17), cw - S(13), { color = grey(0.7) })
        end
        hit(t, cx - math.floor(gap / 2), ty, cw + gap, ch, picks[i].open)
        ::continue::
    end
end

--- The year in reading: a square a day in weeks side by side (Monday at the top), darker the more
--- you read that day; the latest weeks when the card can't hold them all; under it the hours, the
--- days read and the longest run of days.
function Page:paintYear(bb, x, y, w, h, t)
    card(bb, x, y, w, h)
    local p = pad()
    local hours = math.floor((t.minutes or 0) / 60 + 0.5)
    local ty = y + heading(bb, x, y, w, t.label, hours > 0 and T(_("%1 h"), hours) or HB.shortTime((t.minutes or 0) * 60), nil, HB.ICONS.year)
    local inner = w - 2 * p
    local foot = (y + h - p - ty) >= S(78) and S(20) or 0
    local months = (y + h - p - ty - foot) >= S(64) and S(14) or 0
    local room = y + h - p - ty - foot - months
    local cols = t.cols or 0
    if cols < 1 or room < S(24) then return end
    -- a square's size: as big as shows every week, at least big enough to see; then the latest weeks that fit
    local cell = math.max(S(5), math.min(math.floor(room / 7), math.floor(inner / cols), S(14)))
    local fit = math.min(cols, math.floor(inner / cell))
    local from = cols - fit -- (weeks left out at the start)
    local sq = math.max(2, cell - math.max(1, S(1.5)))
    local shades = { [0] = grey(0.1), grey(0.3), grey(0.5), grey(0.75), BLACK }
    local gx, gy = x + p, ty + months
    if months > 0 then
        local last = -99
        for _i, mo in ipairs(t.months or {}) do
            local c = mo.col - from
            if c >= 1 and c - last >= 4 and gx + (c - 1) * cell + S(24) <= x + w - p then
                words(bb, mo.name, face(10), gx + (c - 1) * cell, ty - S(2), S(40), { color = SOFT })
                last = c
            end
        end
    end
    for _i, c in ipairs(t.cells or {}) do
        local col = c.col - from
        if col >= 1 then
            box(bb, gx + (col - 1) * cell, gy + (c.row - 1) * cell, sq, sq, shades[c.level] or shades[0], math.max(1, math.floor(sq / 4)), HB.heat(c.level))
        end
    end
    local best = math.max(t.best or 0, t.streak_best or 0)
    local grid_w = fit * cell
    local spare = inner - grid_w - S(16)
    if spare >= S(150) then
        -- room beside the squares (a card across the board): the year's figures there, large
        local figs = { { tostring(t.read_days or 0), t.read_days == 1 and _("day read") or _("days read") } }
        if best > 1 then figs[#figs + 1] = { tostring(best), _("best run") } end
        if (t.per_day or 0) > 0 then figs[#figs + 1] = { HB.shortTime(t.per_day * 60), _("a reading day") } end
        local n = math.min(#figs, math.floor(spare / S(88)))
        local col_w = math.floor(spare / math.max(1, n))
        local fy = ty + math.max(0, math.floor((y + h - p - ty - S(46)) / 2))
        for i = 1, n do
            local fx = gx + grid_w + S(16) + (i - 1) * col_w
            local nh = words(bb, figs[i][1], face(18), fx, fy, col_w - S(6), { bold = true })
            words(bb, figs[i][2], face(11), fx, fy + nh - S(2), col_w - S(6), { color = SOFT })
        end
    elseif foot > 0 then
        local line = T(t.read_days == 1 and _("%1 day read") or _("%1 days read"), t.read_days or 0)
        if best > 1 then line = line .. "  \u{00B7}  " .. T(_("best run %1 days"), best) end
        if (t.per_day or 0) > 0 then line = line .. "  \u{00B7}  " .. T(_("%1 a reading day"), HB.shortTime(t.per_day * 60)) end
        words(bb, line, face(12), x + p, y + h - p - S(15), inner, { color = SOFT })
    end
end

--- Quick keys: the quick panel's switches as round keys with their pictures (black: on), its name
--- under each where there's room; a tap on one switches it, anywhere else opens the quick panel.
function Page:paintQuick(bb, x, y, w, h, t)
    t.hits = nil
    card(bb, x, y, w, h)
    local p = pad()
    local n = #(t.keys or {})
    if n == 0 then return end
    local room = h - S(10)
    local slot = math.floor((w - 2 * p) / n)
    local named = room >= S(64) and slot >= S(52)
    local r = math.max(S(9), math.min(S(24), math.floor((room - (named and S(18) or 0)) / 2), math.floor(slot / 2) - S(3)))
    local cy = y + S(5) + math.floor((room - (named and S(18) or 0)) / 2)
    for i, k in ipairs(t.keys) do
        local cx = x + p + (i - 1) * slot + math.floor(slot / 2)
        if k.on then bb:paintCircle(cx, cy, r, HB.tint("quick") or BLACK) else bb:paintCircle(cx, cy, r, BLACK, line_w()) end
        local isz = math.floor(r * 1.15)
        icon(bb, k.icon, cx - math.floor(isz / 2), cy - math.floor(isz / 2), isz, k.on, "panel")
        if named then words(bb, k.label, face(11), x + p + (i - 1) * slot, cy + r + S(2), slot, { centre = true, bold = k.on, color = k.on and BLACK or SOFT }) end
        hit(t, x + p + (i - 1) * slot, y, slot, h, k.open)
    end
end

--- Music: what plays and who by, with previous, play / pause and next; nothing playing: says so (a tap: its library).
function Page:paintMusic(bb, x, y, w, h, t)
    t.hits = nil
    card(bb, x, y, w, h)
    local p = pad()
    -- (a podcast's card: how much of the episode is left instead, and "Nothing new" with none to offer)
    local state = t.title and (t.playing and _("Playing") or _("Paused")) or nil
    if t.id == "podcasts" and t.title then state = t.playing and _("Playing") or (t.left or (t.started and _("Paused") or nil)) end
    local ty = y + heading(bb, x, y, w, t.label, state, nil, HB.ICONS[t.id])
    if not t.title then
        words(bb, t.id == "podcasts" and _("Nothing new") or _("Nothing playing"), face(13), x + p, ty, w - 2 * p, { color = SOFT })
        return
    end
    -- its keys along the card's foot: previous, play / pause (the black one), next; a card too short
    -- for them under its words: play / pause alone, at the right of the words
    local below = y + h - p - ty - S(40)
    local r = math.min(S(19), math.floor(below / 2))
    local beside = t.actions and r < S(11)
    local tw = w - 2 * p - (beside and S(46) or 0)
    local th = words(bb, t.title, face(14), x + p, ty, tw, { bold = true })
    if t.by then words(bb, t.by, face(12), x + p, ty + th, tw, { color = SOFT }) end
    -- (how far into the episode, when there's room over the keys)
    if t.share and not beside and y + h - p - 2 * r - S(14) > ty + th + (t.by and S(18) or 0) + S(4) then
        bar(bb, x + p, y + h - p - 2 * r - S(14), w - 2 * p, t.share, nil, nil, HB.tint(t.id))
    end
    if not t.actions then return end
    local function tri(cx, cy, dir, size, color) -- (a triangle pointing right (1) or left (-1), a line at a time)
        for i = -size, size do
            local len = math.floor((size - math.abs(i)) * 1.1)
            if len > 0 then bb:paintRect(dir > 0 and (cx - math.floor(size / 2)) or (cx + math.floor(size / 2) - len), cy + i, len, 1, color) end
        end
    end
    local function toggle(cx, cy, rr)
        local g = math.max(3, math.floor(rr * 0.42))
        local bw = math.max(2, math.floor(g * 0.6))
        bb:paintCircle(cx, cy, rr, BLACK)
        if t.playing then
            bb:paintRect(cx - g, cy - g, bw, 2 * g, WHITE)
            bb:paintRect(cx + g - bw, cy - g, bw, 2 * g, WHITE)
        else
            tri(cx + 1, cy, 1, g, WHITE)
        end
    end
    if beside then
        local rr = S(18)
        local cx, cy = x + w - p - rr, math.min(y + h - p - rr, ty + rr)
        toggle(cx, cy, rr)
        hit(t, cx - rr - S(8), cy - rr - S(8), 2 * rr + S(16) + p, 2 * rr + S(16), t.actions.toggle)
        return
    end
    local cy = y + h - p - r
    local step = math.min(math.floor((w - 2 * p) / 3), 2 * r + S(22))
    local mid = x + math.floor(w / 2)
    local g = math.max(3, math.floor(r * 0.42))
    for i, key in ipairs({ "prev", "toggle", "next" }) do
        local cx = mid + (i - 2) * step
        if key == "toggle" then
            toggle(cx, cy, r)
        elseif t.actions[key] then
            bb:paintCircle(cx, cy, r, EDGE, line_w())
            local dir = key == "next" and 1 or -1
            tri(cx - dir * 2, cy, dir, g, BLACK)
            bb:paintRect(cx + dir * (math.floor(g / 2) + 1) - 1, cy - g, math.max(2, S(2)), 2 * g, BLACK)
        end
        if t.actions[key] then hit(t, cx - math.floor(step / 2), cy - r - S(6), step, 2 * r + S(12), t.actions[key]) end
    end
end

Page.PAINT = { music = "paintMusic", podcasts = "paintMusic", book = "paintBook", calendar = "paintCalendar", paper = "paintPaper", notes = "paintNotes", house = "paintHouse",
    recipes = "paintRecipes", games = "paintGames", discover = "paintDiscover", streak = "paintStreak", week = "paintWeek",
    goal = "paintGoal", books = "paintBooks", year = "paintYear", quick = "paintQuick" }

function Page:paintOne(bb, x, y, t)
    local pl = self.places[t.id]
    if not pl then return end
    local ok, err = pcall(function() self[Page.PAINT[t.id]](self, bb, x + pl.x, y + pl.y, pl.w, pl.h, t) end)
    if not ok and not self.warned then
        self.warned = true
        Log.warn("home board: drawing", t.id, tostring(err))
    end
end

function Page:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    -- (Home stays under the other tabs: when it's seen again and the day's files have
    -- changed since it was drawn, Home is asked to draw it again)
    local now = os.time()
    if not self.asked and now - (self.checked or now) >= HB.CHECK then
        self.checked = now
        if HB.signature() ~= self.sig then
            self.asked = true
            Log.info("home board: the day's files changed; drawn again")
            require("ui/uimanager"):nextTick(function()
                local ok, res = pcall(function() local Home = home_api(); return Home and Home.rebuildActive() end)
                if not ok or res ~= true then Log.warn("home board: not drawn again:", tostring(res)) end
            end)
        end
    end
    bb:paintRect(x, y, self.w, self.h, WHITE)
    if self.places.greet then
        local g = self.places.greet
        self:paintGreeting(bb, x + g.x, y + g.y, g.w, g.h)
    end
    if self.house_bits then
        local hp = self.places.house
        self.house_bits.dimen = hp and Geom:new{ x = x + hp.x, y = y + hp.y, w = hp.w, h = hp.h } or nil
    end
    for _i, t in ipairs(self.things) do
        local pl = self.places[t.id]
        if pl then
            self:paintOne(bb, x, y, t)
            local tg = t.target
            if tg then
                tg._focus_rect = { x = x + pl.x, y = y + pl.y, w = pl.w, h = pl.h }
                if self.menu and self.menu._zen_home_focus_id == tg.id then
                    -- (the card the 5-way is on: a heavy line round it, white inside that so it shows on the book's black card)
                    local fw = math.max(3, S(3))
                    bb:paintBorder(x + pl.x - fw, y + pl.y - fw, pl.w + 2 * fw, pl.h + 2 * fw, fw, BLACK, radius() + fw)
                    bb:paintBorder(x + pl.x, y + pl.y, pl.w, pl.h, math.max(1, S(1)), WHITE, radius())
                end
                self:badge(bb, x + pl.x - S(5), y + pl.y - S(5), t) -- (at the card's corner, not over its words)
            end
        end
    end
end

--- The house again (its refresher: a new answer from Home Assistant): its tile drawn over.
function Page:paintHouseBits(bb)
    if not (self.dimen and self.house_bits and self.house_bits.dimen) then return end
    local d = self.house_bits.dimen
    bb:paintRect(d.x, d.y, d.w, d.h, WHITE)
    for _i, t in ipairs(self.things) do
        if t.id == "house" then self:paintOne(bb, self.dimen.x, self.dimen.y, t) end
    end
end

local function open_thing(t, what)
    Log.info("home board: opened", what or t.id)
    local ok, err = pcall(what and t or t.open)
    if not ok then Log.warn("home board: opening", what or t.id, tostring(err)) end
end

--- A tap: what's under it opens (a card's own part first: a book of the list, a note, ＋).
function Page:onTapBoard(_arg, ges)
    local pos = ges and ges.pos
    if not (pos and self.dimen and self.dimen:contains(pos)) then return false end
    for _i, t in ipairs(self.things) do
        local pl = self.places[t.id]
        if pl and pos.x >= self.dimen.x + pl.x and pos.x < self.dimen.x + pl.x + pl.w
                and pos.y >= self.dimen.y + pl.y and pos.y < self.dimen.y + pl.y + pl.h then
            for _j, h in ipairs(t.hits or {}) do
                if pos.x >= h.x and pos.x < h.x + h.w and pos.y >= h.y and pos.y < h.y + h.h then
                    open_thing(h.open, t.id .. "'s part")
                    return true
                end
            end
            open_thing(t)
            return true
        end
    end
    return false
end

HB.Page = Page

--- The board's drawing, for the end of a book drawn as the board (gzreader_endboard.lua): its cards,
--- words, tiles and tracks look the same there.
HB.draw = { card = card, words = words, para = para, face = face, heading = heading, tile = tile, bar = bar, icon = icon,
    box = box, hit = hit, pad = pad, radius = radius, line_w = line_w, share_of = share_of,
    EDGE = EDGE, SOFT = SOFT, TRACK = TRACK, FAINT = FAINT }

--- Home's row: the board, ctx.width x ctx.height (ZenOS's home_page.lua calls it).
function HB.build(ctx)
    local plugin = plugin_of()
    local all = HB.things(plugin, ctx)
    local things = HB.shown(all) -- (less what was taken off it: a hold on the board)
    local ids = {}
    for i, t in ipairs(things) do ids[i] = t.id end
    local page = Page:new{ w = ctx.width, h = ctx.height, things = things, menu = ctx.menu,
        places = HB.layout(ids, ctx.width, ctx.height, S(1)) }
    page.dimen = Geom:new{ w = ctx.width, h = ctx.height }
    page.sig, page.checked = HB.signature(), os.time()
    -- the house kept current: asked again on the minute's tick (every HOUSE_EVERY s, Wi-Fi on), drawn again when it changed
    local house_t
    for _i, t in ipairs(page.things) do if t.id == "house" then house_t = t end end
    if house_t and type(ctx.registerClockRefresh) == "function" then
        page.house_bits = { paintTo = function(_self, bb) page:paintHouseBits(bb) end }
        local shown = HB.houseSig(house_t.status)
        ctx.registerClockRefresh(function(keys)
            if type(keys) == "table" then
                for _i, k in ipairs(keys) do if k == "time" then HB.houseTick(plugin, os.time()) end end
            end
            local okc, cached = pcall(function() return require("gzreader_homeassistant").loadCache() end)
            local st = okc and HB.houseStatus(cached) or nil
            local sig = HB.houseSig(st)
            if not st or sig == shown then return false end
            shown, house_t.status = sig, st
            return true
        end, page.house_bits, { "time", "gz_house" })
        -- (kept a while ago: asked for at once)
        require("ui/uimanager"):nextTick(function() HB.houseTick(plugin, os.time()) end)
    end
    page.open_book = ctx.openBook
    -- the music's card kept current: another track, play or pause from anywhere
    local okm, Mus = pcall(require, "gzreader_music")
    if okm and type(Mus) == "table" and type(Mus.listeners) == "table" then
        local has_music = false
        for _i, t in ipairs(things) do if t.id == "music" or t.id == "podcasts" then has_music = true end end
        Mus.listeners["home board"] = has_music and function() HB.again() end or nil
    end
    if Device:isTouchDevice() then
        page.ges_events = { TapBoard = { GestureRange:new{ ges = "tap", range = function() return page.dimen end } },
            HoldBoard = { GestureRange:new{ ges = "hold", range = function() return page.dimen end } } }
        -- a hold anywhere on the board: which cards are on it (not Home's widget list: the board is one row of Home's)
        function page:onHoldBoard(_arg, ges)
            if not (ges and ges.pos and self.dimen and self.dimen:contains(ges.pos)) then return false end
            HB.editMenu(all)
            return true
        end
    end
    -- the 5-way's stops and the letters: one for each card (Home's own machinery)
    if type(ctx.registerHomeFocusTarget) == "function" then
        for _i, t in ipairs(things) do
            local pl = page.places[t.id]
            if pl then
                t.target = { key = "gz:board:" .. t.id, subrow = pl.row, col = pl.col, width = pl.w, height = pl.h,
                    own_focus_box = true, activate = function()
                        open_thing(t)
                        return true
                    end }
                ctx.registerHomeFocusTarget(t.target, { getSize = function() return Geom:new{ w = 1, h = 1 } end })
            end
        end
    end
    Log.info("home board: built with", #things, "cards,", ctx.width, "x", ctx.height)
    return page
end

return HB
