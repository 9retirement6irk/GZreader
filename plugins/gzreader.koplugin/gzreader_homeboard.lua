--[[
Home as a widget board: one of the views of the Home tab (on Home: quick panel →
View → Widget board, beside Bookshelf, the lists and Tiles; gzreader_homemenu.lua).
It took the place of the Desk view (2026-12): a Kindle whose Home was a desk has
the board.

The shelf Home shows your books; the board shows your day, as things on a desk:
an open book (the one you're reading), a tear-off calendar, the folded paper, a
sticky note with a pencil, a thermostat, a recipe tin, a game board with a die,
a candle (your streak), a wall chart (this week), a jar (the year's goal), a
parcel (Discover: a book from your BookOrbit library) and, along the desk's
front edge, the books you read lately. Few words: each thing says one thing.
Each is something to tap (or reach with the 5-way, or its letter) and opens what
it is. A thing whose service isn't set up isn't on the desk; the rest close up.
Home keeps its status bar; the tab bar is drawn as a strip of pages while Home is
the board (ZenOS's navbar.lua: Home, Downloads, … with arrows to the next one).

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
    EVENTS = 3,         -- events on the calendar's card
    BOOKS = 4,          -- books read lately on the last card (as many as fit)
    HOUSE_EVERY = 120,  -- seconds between asking Home Assistant while the board is shown (and Wi-Fi is on)
    -- how tall each band of the board is, of what's there (HB.layout)
    BANDS = {
        { id = "top", weight = 27 },     -- the book you're reading, the calendar
        { id = "mid", weight = 22 },     -- the paper, the notes
        { id = "things", weight = 19 },  -- house, recipe tin, game board, Discover
        { id = "reading", weight = 19 }, -- streak, this week, the goal
        { id = "books", weight = 11 },   -- read lately, along the desk's front edge
    },
}

--- ZenOS's Home (its page's functions), or nil.
local function home_api()
    local ok, home = pcall(function() return require("common/shared_state").get(require("gzreader_tabs").zen(), "home") end)
    return ok and type(home) == "table" and home or nil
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
    end)
    if not ok then Log.warn("home board: Home not drawn again:", tostring(err)) end
    return on == true
end

--- Whether Home is the tab shown (nothing over it): the quick panel's View offers the board there.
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
    local function tab(id) return function() local open = rawget(_G, "__ZEN_UI_NAVBAR_OPEN_TAB"); if open then open(id) end end end

    -- the book you're reading (or a way to the books, with none yet)
    local book = ctx and ctx.data and type(ctx.data.getFeaturedBook) == "function"
        and try(function() return ctx.data:getFeaturedBook("recently_read", "default", false) end) or nil
    if book and book.path then
        add({ id = "book", title = book.title, by = book.authors, percent = HB.percent(book.percent_finished or book.percent),
            cover = book.cover_bb, -- (Home's own picture of it: not ours to free)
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
        local lines = {}
        for _i, ev in ipairs(try(Cal.upcoming, Cal.events or {}, now, HB.EVENTS, 2) or {}) do
            lines[#lines + 1] = (try(Cal.cardWhen, ev, now) or "") .. "  " .. tostring(ev.title or "")
        end
        add({ id = "calendar", label = _("Calendar"), month = os.date("%B", now), day = tostring(tonumber(os.date("%d", now))), weekday = os.date("%A", now),
            lines = lines, open = function() Cal.show(plugin) end })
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

    -- Memos: the latest notes, with Write, Draw and Journal
    local Notes = try(require, "gzreader_notes")
    if Notes and try(function() return Notes.client(plugin):isConnected() end) then
        -- (the Notes tab's own list when it's been opened: newer than the file)
        local list = type(Notes.notes) == "table" and #Notes.notes > 0 and Notes.notes or nil
        if not list then
            local cache = try(function() return require("gzreader_memos").loadCache() end)
            list = cache and type(cache.notes) == "table" and cache.notes or {}
        end
        local notes, count = {}, 0
        for _i, m in ipairs(list) do
            if type(m) == "table" and not m.archived and not m.parent then
                count = count + 1
                local words = #notes < HB.NOTES and HB.noteText(m) or ""
                if words ~= "" then notes[#notes + 1] = { text = words, open = function() Notes.showNote(plugin, m) end } end
            end
        end
        -- (a new note on a page of its own: its words typed; the sticky note to scribble on is the quick panel's)
        local actions = { { label = _("Write"), open = function() Notes.edit(plugin, nil) end } }
        if try(Notes.canDraw, plugin) then actions[#actions + 1] = { label = _("Draw"), open = function() Notes.draw(plugin) end } end
        actions[#actions + 1] = { label = _("Journal"), open = function() Notes.journal(plugin) end }
        add({ id = "notes", label = _("Notes"), notes = notes, actions = actions,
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
            add({ id = "discover", label = _("Discover"), title = pick.title, by = pick.author,
                open = function() require("gzreader_bookpage").show(require("gzreader_browser"):new(plugin), pick) end })
        end
    end

    books_card()
    return out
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
    { id = "house", label = _("House") },
    { id = "recipes", label = _("Recipes") },
    { id = "games", label = _("Game board") },
    { id = "discover", label = _("Discover") },
    { id = "streak", label = _("Day streak") },
    { id = "week", label = _("This week") },
    { id = "goal", label = _("Goal") },
    { id = "books", label = _("Read lately") },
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

--- Where the desk's things go on a w x h board (pure). `ids`: the things there are
--- (HB.things' ids, in any order); `s`: one scaled pixel's worth (S(1); 1 in tests).
--- → { [id] = { x, y, w, h, row, col } }: bands down the board (HB.BANDS), each
--- shared by what's in it; a band with nothing in it gives its room to the others.
function HB.layout(ids, w, h, s)
    s = s or 1
    local has = {}
    for _i, id in ipairs(ids or {}) do has[id] = true end
    local m, gap = math.floor(12 * s), math.floor(12 * s)
    local rows = { top = {}, mid = {}, things = {}, reading = {}, books = {} }
    -- (who shares each band, left to right, and how much of its width each takes)
    -- the book is the big thing; beside it the calendar, or the paper when there's no calendar
    local beside = has.calendar and "calendar" or has.paper and "paper" or nil
    if has.book then rows.top[#rows.top + 1] = { "book", beside and 0.62 or 1 } end
    if beside then rows.top[#rows.top + 1] = { beside, has.book and 0.38 or 1 } end
    if has.paper and beside ~= "paper" then rows.mid[#rows.mid + 1] = { "paper", 1.25 } end
    if has.notes then rows.mid[#rows.mid + 1] = { "notes", 1 } end
    for _i, id in ipairs({ "house", "recipes", "games", "discover" }) do if has[id] then rows.things[#rows.things + 1] = { id, 1 } end end
    for _i, id in ipairs({ "streak", "week", "goal" }) do if has[id] then rows.reading[#rows.reading + 1] = { id, 1 } end end
    -- (one thing alone in either of those bands sits with the other band's)
    if #rows.things + #rows.reading <= 4 and #rows.things > 0 and #rows.reading > 0 then
        for _i, part in ipairs(rows.reading) do rows.things[#rows.things + 1] = part end
        rows.reading = {}
    end
    if has.books then rows.books[#rows.books + 1] = { "books", 1 } end
    local bands, total = {}, 0
    for _i, b in ipairs(HB.BANDS) do
        if #rows[b.id] > 0 then
            bands[#bands + 1] = b
            total = total + b.weight
        end
    end
    local out = {}
    if #bands == 0 then return out end
    -- (the books read lately lie along the desk's front edge: across the whole board, at its foot)
    local edge = has.books and math.max(math.floor(44 * s), math.floor(h * 0.1)) or 0
    local upper = has.books and #bands - 1 or #bands
    local upper_total = has.books and total - HB.BANDS[#HB.BANDS].weight or total
    local room = h - edge - 2 * m - math.max(0, upper - 1) * gap
    -- (a desk with little on it doesn't stretch its things down the whole screen)
    local tallest = math.floor(h * 0.4)
    local y = m
    for r, b in ipairs(bands) do
        if b.id == "books" then
            out.books = { x = 0, y = h - edge, w = w, h = edge, row = r, col = 1 }
        else
            local bh = math.min(tallest, math.floor(room * b.weight / upper_total))
            local parts, sum = rows[b.id], 0
            for _i, p in ipairs(parts) do sum = sum + p[2] end
            local inner = w - 2 * m - (#parts - 1) * gap
            local x = m
            for c, p in ipairs(parts) do
                local pw = c == #parts and (w - m - x) or math.floor(inner * p[2] / sum)
                out[p[1]] = { x = x, y = y, w = pw, h = bh, row = r, col = c }
                x = x + pw + gap
            end
            y = y + bh + gap
        end
    end
    return out
end

---------------------------------------------------------------- the drawing

local Page = InputContainer:extend{ w = 0, h = 0, things = nil, places = nil, menu = nil }

function Page:getSize() return Geom:new{ w = self.w, h = self.h } end

local WHITE, BLACK = Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK
local function grey(v) return Blitbuffer.gray(v) end
local DESK, GRAIN, SHADOW, PAPER, MID = grey(0.2), grey(0.27), grey(0.5), grey(0.07), grey(0.42)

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

local function line_w() return math.max(2, S(2)) end

--- A flat thing lying on the desk: its shadow down and to the right, its face, a black line round it.
local function slab(bb, x, y, w, h, fill, r)
    local d = S(4)
    if r and r > 0 then
        bb:paintRoundedRect(x + d, y + d, w, h, SHADOW, r)
        bb:paintRoundedRect(x, y, w, h, fill or WHITE, r)
        bb:paintBorder(x, y, w, h, line_w(), BLACK, r)
    else
        bb:paintRect(x + d, y + d, w, h, SHADOW)
        bb:paintRect(x, y, w, h, fill or WHITE)
        bb:paintBorder(x, y, w, h, line_w(), BLACK)
    end
end

--- Lines of print: grey rules down a column (the last one short).
local function print_lines(bb, x, y, w, h, color)
    local step = S(9)
    local n = math.floor(h / step)
    for i = 0, n - 1 do
        bb:paintRect(x, y + i * step, i == n - 1 and math.floor(w * 0.6) or w, math.max(1, S(2)), color or MID)
    end
end

--- A small label on a white plate, centred at (cx, y): what a thing is, or its one figure.
local function plate(bb, cx, y, str, max_w, size)
    if not str or str == "" then return 0 end
    local TextWidget = require("ui/widget/textwidget")
    local t = TextWidget:new{ text = str, face = face(size or 13), bold = true, max_width = max_w - S(14) }
    local sz = t:getSize()
    local pw, ph = sz.w + S(14), sz.h + S(6)
    local px = cx - math.floor(pw / 2)
    bb:paintRoundedRect(px, y, pw, ph, WHITE, math.floor(ph / 2))
    bb:paintBorder(px, y, pw, ph, math.max(1, S(1)), BLACK, math.floor(ph / 2))
    t:paintTo(bb, px + S(7), y + S(3))
    t:free()
    return ph
end

local function key_hints()
    local gs = rawget(_G, "G_reader_settings")
    return Device:hasKeyboard() and not Device:isTouchDevice() and gs and gs:nilOrTrue("gzreader_tab_key_hints")
end

--- A thing's letter key (Kindle Keyboard) in a square at its place's top left.
function Page:badge(bb, x, y, t)
    local tg = t and t.target
    if not (tg and tg.shortcut and key_hints()) then return end
    local side = S(20)
    pcall(function()
        local icon = require("ui/widget/menu").getItemShortCutIcon(nil, Geom:new{ w = side, h = side }, tg.shortcut, "square")
        bb:paintRect(x, y, side, side, WHITE)
        icon:paintTo(bb, x, y)
        if icon.free then icon:free() end
    end)
end

function Page:coverFor(t, max_w, max_h)
    if not t.cover or max_w < S(30) or max_h < S(40) then return nil end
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

--- A part of a thing that opens something of its own (the pencil: a new note; a book on the edge): remembered for the tap.
local function hit(t, x, y, w, h, open)
    t.hits = t.hits or {}
    t.hits[#t.hits + 1] = { x = x, y = y, w = w, h = h, open = open }
end

--- The book you're reading, lying open: its cover (or its name) on the left page, how far through on the right,
--- a ribbon down the fold.
function Page:paintBook(bb, x, y, w, h, t)
    local bw, bh = w - S(6), h - S(10)
    slab(bb, x, y + S(4), bw, bh, BLACK, S(5))
    local px, py, pw, ph = x + S(6), y + S(9), math.floor((bw - S(12)) / 2), bh - S(10)
    bb:paintRect(px, py, pw, ph, WHITE)
    bb:paintRect(px + pw + 1, py, pw, ph, WHITE)
    bb:paintRect(px + pw, py, math.max(1, S(1)), ph, MID)
    -- the left page
    local pad = S(10)
    local cover = self:coverFor(t, pw - 2 * pad, ph - 2 * pad)
    if cover then
        local cx, cy = px + math.floor((pw - cover:getWidth()) / 2), py + math.floor((ph - cover:getHeight()) / 2)
        bb:blitFrom(cover, cx, cy, 0, 0, cover:getWidth(), cover:getHeight())
        bb:paintBorder(cx, cy, cover:getWidth(), cover:getHeight(), math.max(1, S(1)), BLACK)
    else
        local ty = py + pad
        ty = ty + para(bb, t.title, face(17, true), px + pad, ty, pw - 2 * pad, math.floor(ph * 0.55), { bold = true }) + S(4)
        ty = ty + para(bb, t.by, face(13, true), px + pad, ty, pw - 2 * pad, math.floor(ph * 0.25), { color = grey(0.7) }) + S(8)
        if py + ph - ty > S(20) then print_lines(bb, px + pad, ty, pw - 2 * pad, py + ph - pad - ty) end
    end
    -- the right page: print, and how far through at its foot (with its cover on the left: its name above)
    local rx, rw = px + pw + 1 + pad, pw - 2 * pad
    local ry = py + pad
    if cover then ry = ry + para(bb, t.title, face(16, true), rx, ry, rw, math.floor(ph * 0.45), { bold = true }) + S(8) end
    local figure = t.percent or "\u{2192}"
    local fh = S(40)
    if py + ph - pad - fh - ry > S(18) then print_lines(bb, rx, ry, rw, py + ph - pad - fh - ry) end
    words(bb, figure, face(math.max(22, math.min(34, math.floor(ph / S(4.6)))), true), rx, py + ph - pad - fh + S(2), rw, { bold = true, right = true })
    -- the ribbon
    local rbw = S(12)
    bb:paintRect(px + pw - math.floor(rbw / 2), y, rbw, bh + S(10), MID)
    bb:paintBorder(px + pw - math.floor(rbw / 2), y, rbw, bh + S(10), math.max(1, S(1)), BLACK)
end

--- A tear-off calendar: the month on its black head, the day large, the weekday, a dot for each thing coming up.
function Page:paintCalendar(bb, x, y, w, h, t)
    local cw, ch = math.min(w - S(8), math.floor(h * 0.95)), h - S(12)
    local cx = x + math.floor((w - cw) / 2)
    local top = y + S(8)
    slab(bb, cx, top, cw, ch, WHITE, S(5))
    local head = math.max(S(24), math.floor(ch * 0.17))
    bb:paintRect(cx + line_w(), top + line_w(), cw - 2 * line_w(), head, BLACK)
    words(bb, tostring(t.month):upper(), face(13), cx, top + math.floor((head - S(16)) / 2) + line_w(), cw, { bold = true, centre = true, color = WHITE })
    -- its two rings
    for _i, rx in ipairs({ cx + math.floor(cw * 0.25), cx + math.floor(cw * 0.75) }) do
        bb:paintRoundedRect(rx - S(5), y, S(10), S(18), DESK, S(5))
        bb:paintBorder(rx - S(5), y, S(10), S(18), line_w(), BLACK, S(5))
    end
    local dots = math.min(3, #t.lines)
    local foot = S(16) + (dots > 0 and S(14) or 0)
    local size = math.max(26, math.min(64, math.floor((ch - head - foot) / S(1.25))))
    local dh = words(bb, t.day, face(size, true), cx, top + head + S(2), cw, { bold = true, centre = true })
    local wy = math.min(top + ch - foot - S(4), top + head + dh + S(2))
    words(bb, tostring(t.weekday):upper(), face(12), cx, wy, cw, { bold = true, centre = true })
    for i = 1, dots do
        bb:paintCircle(cx + math.floor(cw / 2) + (i - (dots + 1) / 2) * S(16), top + ch - S(11), S(4), BLACK)
    end
end

--- The paper, folded: its name over a double rule, the headline, print and a picture.
function Page:paintPaper(bb, x, y, w, h, t)
    local pw, ph = w - S(8), h - S(10)
    slab(bb, x, y + S(2), pw, ph, PAPER)
    local pad = S(10)
    local ix, iw = x + pad, pw - 2 * pad
    local ty = y + S(2) + S(6)
    ty = ty + words(bb, _("The Daily Paper"), face(18, true), ix, ty, iw, { bold = true, centre = true }) + S(2)
    bb:paintRect(ix, ty, iw, math.max(1, S(1)), BLACK)
    bb:paintRect(ix, ty + S(3), iw, math.max(1, S(1)), BLACK)
    ty = ty + S(8)
    local room = y + S(2) + ph - pad - ty
    local pic = room > S(50) and iw > S(170) and math.min(math.floor(iw * 0.32), room) or 0
    local tw = iw - (pic > 0 and pic + S(10) or 0)
    local hh = para(bb, t.headline, face(15, true), ix, ty, tw, math.floor(room * 0.72), { bold = true, bg = PAPER })
    if room - hh - S(6) > S(16) then print_lines(bb, ix, ty + hh + S(6), tw, room - hh - S(6)) end
    if pic > 0 then
        bb:paintRect(ix + tw + S(10), ty, pic, pic, MID)
        bb:paintBorder(ix + tw + S(10), ty, pic, pic, math.max(1, S(1)), BLACK)
    end
end

--- Sticky notes, the latest on top in your hand, how many on a plate; beside them a pencil (a tap on it: a new note).
function Page:paintNotes(bb, x, y, w, h, t)
    t.hits = nil
    local pencil_w = S(26)
    local nw, nh = math.min(w - pencil_w - S(10), math.floor(h * 1.15)), h - S(14)
    local nx, ny = x + S(2), y + S(4)
    bb:paintRect(nx + S(8), ny + S(8), nw, nh, MID)
    bb:paintBorder(nx + S(8), ny + S(8), nw, nh, line_w(), BLACK)
    slab(bb, nx, ny, nw, nh, grey(0.1))
    local pad = S(10)
    local latest = t.notes[1] and t.notes[1].text or _("Your notes")
    para(bb, latest, face(15, true), nx + pad, ny + pad, nw - 2 * pad, nh - 2 * pad - S(20), { bold = true, bg = grey(0.1) })
    if t.foot then plate(bb, nx + nw - S(34), ny + nh - S(26), (t.foot:match("%d+") or ""), S(60)) end
    -- the pencil, point down
    local px, ph = x + w - pencil_w, h - S(26)
    local bw = S(12)
    local bx = px + math.floor((pencil_w - bw) / 2)
    bb:paintRect(bx, y + S(2), bw, ph, MID)
    bb:paintBorder(bx, y + S(2), bw, ph, line_w(), BLACK)
    bb:paintRect(bx, y + S(2), bw, S(10), BLACK)
    for i = 0, S(14) - 1 do -- (its point: a triangle, a line at a time)
        local lw = math.max(1, math.floor(bw * (1 - i / S(14))))
        bb:paintRect(bx + math.floor((bw - lw) / 2), y + S(2) + ph + i, lw, 1, i > S(8) and BLACK or MID)
    end
    local write = t.actions and t.actions[1]
    if write then hit(t, px - S(6), y, pencil_w + S(6), h, write.open) end
end

--- The thermostat: a dial with its temperature on a dark face, ticks round it; under it, what the house says.
function Page:paintHouse(bb, x, y, w, h, t)
    local st = t.status
    local says = HB.houseLines(st, os.time())[1]
    if st and #st.open == 0 then says = st.action == "heating" and _("Heating") or st.action == "cooling" and _("Cooling") or st.off and _("Off") or nil end
    local plate_h = says and S(24) or 0
    local r = math.floor(math.min(w - S(10), h - plate_h - S(8)) / 2)
    local cx, cy = x + math.floor(w / 2), y + r + S(2)
    bb:paintCircle(cx + S(4), cy + S(4), r, SHADOW)
    bb:paintCircle(cx, cy, r, WHITE)
    bb:paintCircle(cx, cy, r, BLACK, line_w())
    for i = 0, 23 do -- (ticks: three quarters of the way round, the bottom left open)
        local a = math.rad(135 + i * 270 / 23)
        local tr = r - S(9)
        bb:paintCircle(cx + math.floor(math.cos(a) * tr + 0.5), cy + math.floor(math.sin(a) * tr + 0.5), math.max(1, S(2)), BLACK)
    end
    local inner = math.floor(r * 0.62)
    bb:paintCircle(cx, cy, inner, BLACK)
    local temp = st and st.temp and (require("gzreader_homeassistant").fmt(st.temp) .. "\u{00B0}") or "\u{2302}"
    local size = math.max(14, math.min(28, math.floor(inner / S(1.7))))
    local TextWidget = require("ui/widget/textwidget")
    local tw = TextWidget:new{ text = temp, face = face(size), bold = true, fgcolor = WHITE, max_width = inner * 2 - S(6) }
    local sz = tw:getSize()
    tw:paintTo(bb, cx - math.floor(sz.w / 2), cy - math.floor(sz.h / 2))
    tw:free()
    if says then plate(bb, cx, y + h - plate_h, says, w) end
end

--- The recipe tin: index cards standing in it, its label and how many recipes.
function Page:paintRecipes(bb, x, y, w, h, t)
    local tw, th = math.min(w - S(10), math.floor(h * 1.1)), math.floor(h * 0.68)
    local tx, ty = x + math.floor((w - tw) / 2), y + h - th - S(8)
    -- two cards' tabs above its rim
    local cw = math.floor(tw * 0.34)
    bb:paintRoundedRect(tx + S(10), ty - S(18), cw, S(24), WHITE, S(4))
    bb:paintBorder(tx + S(10), ty - S(18), cw, S(24), line_w(), BLACK, S(4))
    bb:paintRoundedRect(tx + tw - cw - S(10), ty - S(26), cw, S(32), PAPER, S(4))
    bb:paintBorder(tx + tw - cw - S(10), ty - S(26), cw, S(32), line_w(), BLACK, S(4))
    slab(bb, tx, ty, tw, th, MID, S(5))
    local count = t.foot and t.foot:match("%d+") or nil
    local lw, lh = math.min(tw - S(16), S(96)), math.min(th - S(14), count and S(48) or S(28))
    local lx, ly = tx + math.floor((tw - lw) / 2), ty + math.floor((th - lh) / 2)
    bb:paintRect(lx, ly, lw, lh, WHITE)
    bb:paintBorder(lx, ly, lw, lh, math.max(1, S(1)), BLACK)
    local used = words(bb, t.label, face(13, true), lx, ly + S(3), lw, { bold = true, centre = true })
    if count and lh > used + S(18) then words(bb, count, face(17), lx, ly + used + S(2), lw, { bold = true, centre = true }) end
end

--- The game board: a chequered board with a die on its corner; a plate when games are in play.
function Page:paintGames(bb, x, y, w, h, t)
    local says = #(t.lines or {}) > 0 and (#t.lines == 1 and _("1 in play") or T(_("%1 in play"), #t.lines)) or nil
    local plate_h = says and S(24) or 0
    local side = math.min(w - S(12), h - plate_h - S(10))
    local cell = math.floor(side / 4)
    side = cell * 4
    local bx, by = x + math.floor((w - side) / 2), y + S(2)
    slab(bb, bx, by, side, side, WHITE)
    for r = 0, 3 do
        for c = 0, 3 do
            if (r + c) % 2 == 1 then bb:paintRect(bx + c * cell, by + r * cell, cell, cell, MID) end
        end
    end
    bb:paintBorder(bx, by, side, side, line_w(), BLACK)
    -- the die
    local ds = math.max(S(26), math.floor(side * 0.42))
    local dx, dy = bx + side - math.floor(ds * 0.8), by + side - math.floor(ds * 0.8)
    slab(bb, dx, dy, ds, ds, WHITE, S(6))
    local pip, q = math.max(2, math.floor(ds / 11)), math.floor(ds / 4)
    for _i, at in ipairs({ { q, q }, { ds - q, q }, { math.floor(ds / 2), math.floor(ds / 2) }, { q, ds - q }, { ds - q, ds - q } }) do
        bb:paintCircle(dx + at[1], dy + at[2], pip, BLACK)
    end
    if says then plate(bb, x + math.floor(w / 2), y + h - plate_h, says, w) end
end

--- Discover: a parcel tied with string, a tag with the book inside.
function Page:paintDiscover(bb, x, y, w, h, t)
    local pw, ph = w - S(10), h - S(12)
    local px, py = x + S(2), y + S(4)
    slab(bb, px, py, pw, ph, PAPER, S(3))
    -- the string, across and down
    local sw = math.max(2, S(3))
    bb:paintRect(px, py + math.floor(ph * 0.24), pw, sw, BLACK)
    bb:paintRect(px + math.floor(pw * 0.14), py, sw, ph, BLACK)
    -- its tag
    local tx, ty = px + math.floor(pw * 0.14) + S(8), py + math.floor(ph * 0.24) + S(8)
    local tw, th = px + pw - S(8) - tx, py + ph - S(8) - ty
    if tw > S(40) and th > S(24) then
        bb:paintRect(tx, ty, tw, th, WHITE)
        bb:paintBorder(tx, ty, tw, th, math.max(1, S(1)), BLACK)
        local used = para(bb, t.title, face(13, true), tx + S(5), ty + S(3), tw - S(10), th - S(6), { bold = true })
        if th - used - S(8) > S(14) then words(bb, t.by, face(11, true), tx + S(5), ty + S(4) + used, tw - S(10), { color = grey(0.7) }) end
    end
    words(bb, t.label, face(12), px + math.floor(pw * 0.14) + S(8), py + S(3), pw - math.floor(pw * 0.14) - S(14), { bold = true })
end

--- The streak: a candle, its days on it, lit while there's a streak.
function Page:paintStreak(bb, x, y, w, h, t)
    local plate_h = S(24)
    local cw = math.min(S(56), math.floor(w * 0.5))
    local ch = math.floor((h - plate_h) * 0.56)
    local cx = x + math.floor((w - cw) / 2)
    local base_y = y + h - plate_h - S(12)
    local cy = base_y - ch
    slab(bb, cx, cy, cw, ch, WHITE, S(4))
    bb:paintRoundedRect(cx - S(12), base_y, cw + S(24), S(8), BLACK, S(3))
    local mid = cx + math.floor(cw / 2)
    bb:paintRect(mid - 1, cy - S(6), math.max(2, S(2)), S(6), BLACK)
    if (t.days or 0) > 0 then -- (the flame: a drop)
        local fr = math.max(S(7), math.floor((cy - y - S(8)) / 3))
        bb:paintCircle(mid, cy - S(6) - fr, fr, BLACK)
        for i = 0, fr * 2 do
            local lw = math.max(1, math.floor(fr * 2 * (1 - i / (fr * 2))))
            bb:paintRect(mid - math.floor(lw / 2), cy - S(6) - fr - i, lw, 1, BLACK)
        end
        bb:paintCircle(mid, cy - S(6) - fr + math.floor(fr / 3), math.floor(fr / 2), WHITE)
    end
    words(bb, tostring(t.days or 0), face(math.max(16, math.min(26, math.floor(ch / S(2.4)))), true), cx, cy + math.floor(ch / 2) - S(14), cw, { bold = true, centre = true })
    plate(bb, x + math.floor(w / 2), y + h - plate_h, t.label, w)
end

--- This week: a chart pinned up, a bar for each day so far, the week's time under it.
function Page:paintWeek(bb, x, y, w, h, t)
    local plate_h = S(24)
    local pw, ph = math.min(w - S(10), math.floor(h * 1.3)), h - plate_h - S(10)
    local px, py = x + math.floor((w - pw) / 2), y + S(2)
    slab(bb, px, py, pw, ph, WHITE)
    local pad = S(8)
    local th = S(22)
    local bx, by, bw, bh = px + pad, py + pad, pw - 2 * pad, ph - 2 * pad - th
    bb:paintRect(bx, by + bh, bw, math.max(1, S(2)), BLACK)
    local days = t.days or {}
    local most = 1
    for _i, m in ipairs(days) do most = math.max(most, m) end
    local slot = math.floor(bw / 7)
    for i = 1, 7 do
        local m = days[i]
        local cx = bx + (i - 1) * slot + math.floor(slot * 0.15)
        local cw = math.floor(slot * 0.7)
        if m and m > 0 then
            local hgt = math.max(S(3), math.floor(bh * m / most))
            bb:paintRect(cx, by + bh - hgt, cw, hgt, BLACK)
        elseif m then
            bb:paintRect(cx, by + bh - S(3), cw, S(3), MID)
        end
    end
    words(bb, HB.shortTime(t.seconds), face(15), px, py + ph - pad - th + S(4), pw, { bold = true, centre = true })
    plate(bb, x + math.floor(w / 2), y + h - plate_h, t.label, w)
end

--- The year's goal: a jar, a stripe for each book finished, filling to its lid.
function Page:paintGoal(bb, x, y, w, h, t)
    local plate_h = S(24)
    local jw, jh = math.min(S(96), w - S(12)), h - plate_h - S(12)
    local jx, jy = x + math.floor((w - jw) / 2), y + S(4)
    slab(bb, jx, jy, jw, jh, WHITE, S(10))
    bb:paintRect(jx - S(3), jy - S(2), jw + S(6), S(9), BLACK)
    local inner_h = jh - S(14)
    local frac = t.of and t.of > 0 and math.max(0, math.min(1, (t.done or 0) / t.of)) or 0
    local fill = math.floor(inner_h * frac)
    if fill > 0 then
        local fy = jy + jh - S(4) - fill
        bb:paintRect(jx + S(4), fy, jw - S(8), fill, MID)
        local step = math.max(S(5), math.floor(inner_h / math.max(1, t.of)))
        for ly = jy + jh - S(4) - step, fy, -step do bb:paintRect(jx + S(4), ly, jw - S(8), math.max(1, S(2)), BLACK) end
    end
    local figure = tostring(t.done or 0) .. " / " .. tostring(t.of or "?")
    local TextWidget = require("ui/widget/textwidget")
    local tw = TextWidget:new{ text = figure, face = face(15), bold = true, max_width = jw - S(12) }
    local sz = tw:getSize()
    local tx, ty = jx + math.floor((jw - sz.w) / 2), jy + S(14)
    bb:paintRect(tx - S(4), ty - S(1), sz.w + S(8), sz.h + S(2), WHITE)
    tw:paintTo(bb, tx, ty)
    tw:free()
    plate(bb, x + math.floor(w / 2), y + h - plate_h, t.year and (t.label .. " " .. tostring(t.year)) or t.label, w)
end

--- Read lately: the desk's front edge, the books lying along it, each its name and how far through; a tap opens one.
function Page:paintBooks(bb, x, y, w, h, t)
    t.hits = nil
    bb:paintRect(x, y, w, h, grey(0.8))
    bb:paintRect(x, y, w, line_w(), BLACK)
    local n = math.min(#t.books, w >= S(520) and 3 or 2)
    local gap, m = S(8), S(12)
    local bw = math.floor((w - 2 * m - (n - 1) * gap) / n)
    local fills = { PAPER, grey(0.3), WHITE }
    for i = 1, n do
        local b = t.books[i]
        local bh = h - S(14) - ((i % 2 == 0) and 0 or S(4))
        local bx, by = x + m + (i - 1) * (bw + gap), y + h - bh - S(5)
        bb:paintRect(bx, by, bw, bh, fills[(i - 1) % #fills + 1])
        bb:paintBorder(bx, by, bw, bh, line_w(), BLACK)
        local pct_w = 0
        if b.percent then
            local _ph, used = words(bb, b.percent, face(13), bx + S(6), by + math.floor((bh - S(18)) / 2), bw - S(12), { bold = true, right = true }) -- luacheck: ignore
            pct_w = (used or 0) + S(8)
        end
        words(bb, b.title, face(13, true), bx + S(8), by + math.floor((bh - S(18)) / 2), bw - S(16) - pct_w, { bold = true })
        local path = b.path
        hit(t, bx, y, bw, h, function() if self.open_book then self.open_book(path) end end)
    end
end

Page.PAINT = { book = "paintBook", calendar = "paintCalendar", paper = "paintPaper", notes = "paintNotes", house = "paintHouse",
    recipes = "paintRecipes", games = "paintGames", discover = "paintDiscover", streak = "paintStreak", week = "paintWeek",
    goal = "paintGoal", books = "paintBooks" }

function Page:paintOne(bb, x, y, t)
    local pl = self.places[t.id]
    if not pl then return end
    local ok, err = pcall(function() self[Page.PAINT[t.id]](self, bb, x + pl.x, y + pl.y, pl.w, pl.h, t) end)
    if not ok and not self.warned then
        self.warned = true
        Log.warn("home board: drawing", t.id, tostring(err))
    end
end

--- The desk's top: grey, with the grain of its wood down it.
function Page:paintDesk(bb, x, y, w, h)
    bb:paintRect(x, y, w, h, DESK)
    local step = S(26)
    local i = 0
    for gx = x + S(9), x + w - 1, step do
        i = i + 1
        bb:paintRect(gx + (i % 3) * S(4), y, 1, h, GRAIN)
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
    self:paintDesk(bb, x, y, self.w, self.h)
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
                    -- (the thing the 5-way is on: a heavy line round its place, white inside it so it shows on the desk)
                    local fw = math.max(3, S(4))
                    local o = S(4)
                    bb:paintBorder(x + pl.x - o, y + pl.y - o, pl.w + 2 * o, pl.h + 2 * o, fw, BLACK, S(6))
                    bb:paintBorder(x + pl.x - o + fw, y + pl.y - o + fw, pl.w + 2 * (o - fw), pl.h + 2 * (o - fw), math.max(1, S(1)), WHITE, S(4))
                end
                self:badge(bb, x + pl.x - S(7), y + pl.y - S(7), t) -- (on the desk at the thing's corner, not over its words)
            end
        end
    end
end

--- The house again (its refresher: a new answer from Home Assistant): the desk under it, then the thermostat.
function Page:paintHouseBits(bb)
    if not (self.dimen and self.house_bits and self.house_bits.dimen) then return end
    local d = self.house_bits.dimen
    bb:paintRect(d.x, d.y, d.w, d.h, DESK)
    for _i, t in ipairs(self.things) do
        if t.id == "house" then self:paintOne(bb, self.dimen.x, self.dimen.y, t) end
    end
end

local function open_thing(t, what)
    Log.info("home board: opened", what or t.id)
    local ok, err = pcall(what and t or t.open)
    if not ok then Log.warn("home board: opening", what or t.id, tostring(err)) end
end

--- A tap: what's under it opens (a thing's own part first: the pencil, a book on the edge).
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
