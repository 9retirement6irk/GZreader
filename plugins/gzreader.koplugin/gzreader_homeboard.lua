--[[
Home as a widget board: one of the views of the Home tab (on Home: quick panel →
View → Widget board, beside Bookshelf, the lists and Tiles; gzreader_homemenu.lua).
It took the place of the Desk view (2026-12): a Kindle whose Home was a desk has
the board.

The shelf Home shows your books; the board shows your day, as cards: the book
you're reading, the calendar, today's paper, your latest notes (with Write, Draw
and Journal), the house, the recipe box, the game board and the books you read
lately. Each card is something to tap (or reach with the 5-way, or its letter)
and opens what it is. A card whose service isn't set up isn't on the board; the
rest close up. Home keeps its status bar and its tab bar.

- HB.things(plugin, ctx): what's on the board, with what each says and opens.
- HB.layout(ids, w, h, s): where each goes (pure: tested in run_tests.lua).
- HB.Page: the drawing. One of Home's rows (ZenOS's home_page.lua builds it
  as its only row when the setting is on: resolve_rows), so Home's own
  status bar, 5-way, letters and tab bar are as on the shelf Home.
- A hold on the board: which cards are on it (HB.editMenu).

Black, white and greys on every screen, the cards drawn as the Cards menu style
draws its own (common/gz_cards.lua). Nothing here is fetched but the house, asked
again while the board is shown and Wi-Fi is on already; every other card is drawn
from what's kept on the device.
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
        { id = "top", weight = 28 },     -- the book you're reading, the calendar
        { id = "mid", weight = 27 },     -- the paper, the notes
        { id = "things", weight = 21 },  -- house, recipe box, game board
        { id = "books", weight = 24 },   -- read lately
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
    local ok, err = pcall(function()
        local Home = home_api()
        if Home and Home.rebuildActive then Home.rebuildActive() end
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

    books_card()
    return out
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

--- Where the board's cards go on a w x h board (pure). `ids`: the cards there are
--- (HB.things' ids, in any order); `s`: one scaled pixel's worth (S(1); 1 in tests).
--- → { [id] = { x, y, w, h, row, col } }: bands down the board (HB.BANDS), each
--- shared by what's in it; a band with nothing in it gives its room to the others.
function HB.layout(ids, w, h, s)
    s = s or 1
    local has = {}
    for _i, id in ipairs(ids or {}) do has[id] = true end
    local m, gap = math.floor(10 * s), math.floor(10 * s)
    local rows = { top = {}, mid = {}, things = {}, books = {} }
    -- (who shares each band, left to right, and how much of its width each takes)
    -- the book is the big card; beside it the calendar, or the paper when there's no calendar
    local beside = has.calendar and "calendar" or has.paper and "paper" or nil
    if has.book then rows.top[#rows.top + 1] = { "book", beside and 0.62 or 1 } end
    if beside then rows.top[#rows.top + 1] = { beside, has.book and 0.38 or 1 } end
    if has.paper and beside ~= "paper" then rows.mid[#rows.mid + 1] = { "paper", 1 } end
    if has.notes then rows.mid[#rows.mid + 1] = { "notes", 1 } end
    for _i, id in ipairs({ "house", "recipes", "games" }) do if has[id] then rows.things[#rows.things + 1] = { id, 1 } end end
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
    local room = h - 2 * m - (#bands - 1) * gap
    -- (a board with little on it doesn't stretch its cards down the whole screen)
    local tallest = math.floor(h * 0.42)
    local y = m
    for r, b in ipairs(bands) do
        local bh = math.min(tallest, math.floor(room * b.weight / total))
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
    return out
end

---------------------------------------------------------------- the drawing

local Page = InputContainer:extend{ w = 0, h = 0, things = nil, places = nil, menu = nil }

function Page:getSize() return Geom:new{ w = self.w, h = self.h } end

local WHITE, BLACK = Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK
local function grey(v) return Blitbuffer.gray(v) end

local function cards() return require("common/gz_cards") end

--- One line of words at (x, y), no wider than `max_w`; → its height.
local function words(bb, str, face, x, y, max_w, opts)
    if max_w < S(8) or not str or str == "" then return 0 end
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

--- A card: white, with the Cards style's rounded line; → the room inside it (x, y, w, h).
function Page:card(bb, x, y, w, h, dark)
    local C = cards()
    if dark then
        bb:paintRoundedRect(x, y, w, h, BLACK, C.radius())
    else
        bb:paintRoundedRect(x, y, w, h, WHITE, C.radius())
        C.paint(bb, x, y, w, h)
    end
    local pad = S(10)
    return x + pad, y + pad, w - 2 * pad, h - 2 * pad
end

local function key_hints()
    local gs = rawget(_G, "G_reader_settings")
    return Device:hasKeyboard() and not Device:isTouchDevice() and gs and gs:nilOrTrue("gzreader_tab_key_hints")
end

--- A card's letter key (Kindle Keyboard) in a square at (x, y); → the width it took (0: none).
function Page:badge(bb, x, y, t)
    local tg = t and t.target
    if not (tg and tg.shortcut and key_hints()) then return 0 end
    local side = S(20)
    local ok = pcall(function()
        local icon = require("ui/widget/menu").getItemShortCutIcon(nil, Geom:new{ w = side, h = side }, tg.shortcut, "square")
        bb:paintRect(x, y, side, side, WHITE)
        icon:paintTo(bb, x, y)
        if icon.free then icon:free() end
    end)
    return ok and (side + S(6)) or 0
end

--- A card's name at its top left (after its letter key), and (right) what's at its top right; → the height used.
function Page:head(bb, x, y, w, label, right, color, t)
    local f = face(14)
    local hgt, rw = 0, 0
    local bw = self:badge(bb, x, y, t)
    x, w = x + bw, w - bw
    if bw > 0 then hgt = S(20) end
    if right and right ~= "" then
        -- (at the card's right edge, in at most half its width)
        local half = math.floor(w * 0.5)
        local rh, used = words(bb, right, f, x + w - half, y, half, { right = true, color = color or grey(0.6) })
        rw = (used or 0) + S(6)
        hgt = rh
    end
    local lh = words(bb, label, f, x, y, w - rw, { bold = true, color = color })
    return math.max(hgt, lh) + S(4)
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

--- A bar of how far through: `frac` of it filled.
local function bar(bb, x, y, w, frac, fg, bg)
    local hgt = math.max(3, S(5))
    bb:paintRoundedRect(x, y, w, hgt, bg, math.floor(hgt / 2))
    local fw = math.floor(w * math.max(0, math.min(1, frac)))
    if fw > 0 then bb:paintRoundedRect(x, y, math.max(hgt, fw), hgt, fg, math.floor(hgt / 2)) end
    return hgt
end

--- A part of a card that opens something of its own (a note, a book, Write): remembered for the tap.
local function hit(t, x, y, w, h, open)
    t.hits = t.hits or {}
    t.hits[#t.hits + 1] = { x = x, y = y, w = w, h = h, open = open }
end

--- The book you're reading: the dark card. Its cover, its name, how far through.
function Page:paintBook(bb, x, y, w, h, t)
    local ix, iy, iw, ih = self:card(bb, x, y, w, h, true)
    local started = t.percent and t.percent ~= "0%"
    local cover = self:coverFor(t, math.floor(iw * 0.34), ih)
    local tx = ix
    if cover then
        bb:blitFrom(cover, ix, iy + math.floor((ih - cover:getHeight()) / 2), 0, 0, cover:getWidth(), cover:getHeight())
        tx = ix + cover:getWidth() + S(12)
    end
    local tw = ix + iw - tx
    local ty = iy
    local kw = self:badge(bb, tx, ty, t)
    local head_h = words(bb, not t.percent and _("Your books") or started and _("Continue reading") or _("Start reading"),
        face(14), tx + kw, ty, tw - kw, { color = grey(0.25) })
    ty = ty + math.max(kw > 0 and S(20) or 0, head_h) + S(4)
    -- (the button and the bar stay at the card's foot; the name and who wrote it take what's above)
    local button_h = S(38)
    local foot = button_h + (started and S(30) or 0) + S(6)
    local room = math.max(S(20), iy + ih - foot - ty)
    ty = ty + para(bb, t.title, face(23), tx, ty, tw, math.floor(room * 0.68), { bold = true, bg = BLACK, color = WHITE }) + S(3)
    para(bb, t.by, face(16), tx, ty, tw, math.max(0, iy + ih - foot - ty), { bg = BLACK, color = grey(0.2) })
    local fy = iy + ih - button_h
    if started then
        local py = fy - S(30)
        local _ph, pw = words(bb, t.percent, face(16), tx, py, tw, { bold = true, color = WHITE }) -- luacheck: ignore
        bar(bb, tx + (pw or 0) + S(8), py + S(8), tw - (pw or 0) - S(8), (tonumber(t.percent:match("%d+")) or 0) / 100, WHITE, grey(0.7))
    end
    -- the button: white on the dark card
    local label = not t.percent and _("Open Downloads") or started and _("Resume") or _("Read")
    local bw = math.min(tw, S(150))
    bb:paintRoundedRect(tx, fy, bw, button_h, WHITE, math.floor(button_h / 2))
    local lh = require("ui/widget/textwidget"):new{ text = label, face = face(16), bold = true }
    local lsz = lh:getSize()
    lh:paintTo(bb, tx + math.floor((bw - lsz.w) / 2), fy + math.floor((button_h - lsz.h) / 2))
    lh:free()
end

function Page:paintCalendar(bb, x, y, w, h, t)
    local ix, iy, iw, ih = self:card(bb, x, y, w, h)
    local ty = iy + self:head(bb, ix, iy, iw, t.weekday, t.month, nil, t)
    local big = face(math.max(22, math.min(40, math.floor(ih / S(4.2)))))
    ty = ty + words(bb, t.day, big, ix, ty, iw, { bold = true }) + S(2)
    if #t.lines == 0 then
        para(bb, _("Nothing coming up."), face(15), ix, ty, iw, iy + ih - ty, { color = grey(0.6) })
        return
    end
    for _i, line in ipairs(t.lines) do
        if ty + S(18) > iy + ih then break end
        ty = ty + words(bb, line, face(15), ix, ty, iw) + S(3)
    end
end

function Page:paintPaper(bb, x, y, w, h, t)
    local ix, iy, iw, ih = self:card(bb, x, y, w, h)
    local ty = iy + self:head(bb, ix, iy, iw, t.label, t.foot, nil, t)
    ty = ty + para(bb, t.headline, face(20, true), ix, ty, iw, math.floor((iy + ih - ty) * (t.story and 0.5 or 1)), { bold = true }) + S(4)
    if t.story then para(bb, t.story, face(15, true), ix, ty, iw, iy + ih - ty) end
end

--- Notes: Write, Draw and Journal as pills along the foot; above them the latest notes, a line between.
function Page:paintNotes(bb, x, y, w, h, t)
    local ix, iy, iw, ih = self:card(bb, x, y, w, h)
    t.hits = nil
    local ty = iy + self:head(bb, ix, iy, iw, t.label, t.foot, nil, t)
    local pill_h = S(34)
    local py = iy + ih - pill_h
    local n = #t.actions
    local gap = S(6)
    local pw = math.floor((iw - (n - 1) * gap) / n)
    for i, a in ipairs(t.actions) do
        local px = ix + (i - 1) * (pw + gap)
        bb:paintBorder(px, py, pw, pill_h, cards().border(), BLACK, math.floor(pill_h / 2))
        local tw = require("ui/widget/textwidget"):new{ text = a.label, face = face(15), bold = true, max_width = pw - S(8) }
        local sz = tw:getSize()
        tw:paintTo(bb, px + math.floor((pw - sz.w) / 2), py + math.floor((pill_h - sz.h) / 2))
        tw:free()
        hit(t, px, py, pw, pill_h, a.open)
    end
    local room = py - S(8) - ty
    if #t.notes == 0 then
        para(bb, _("Your notes will be here."), face(15), ix, ty, iw, room, { color = grey(0.6) })
        return
    end
    local shown = #t.notes
    -- (each note needs room for a line or two: fewer notes on a short card)
    while shown > 1 and math.floor(room / shown) < S(38) do shown = shown - 1 end
    local each = math.floor(room / shown)
    for i = 1, shown do
        local note = t.notes[i]
        local ny = ty + (i - 1) * each
        if i > 1 then bb:paintRect(ix, ny - S(3), iw, 1, grey(0.25)) end
        para(bb, note.text, face(15), ix, ny, iw, each - S(6))
        hit(t, ix, ny, iw, each - S(4), note.open)
    end
end

function Page:paintHouse(bb, x, y, w, h, t)
    local ix, iy, iw, ih = self:card(bb, x, y, w, h)
    local st = t.status
    local HA = require("gzreader_homeassistant")
    local right = st and (st.action == "heating" and _("Heating") or st.action == "cooling" and _("Cooling") or st.off and _("Off")) or nil
    local ty = iy + self:head(bb, ix, iy, iw, t.label, right, nil, t)
    if st and st.temp then
        local big = face(math.max(20, math.min(34, math.floor(ih / S(4.4)))))
        local bh, bw = words(bb, HA.fmt(st.temp) .. "\u{00B0}", big, ix, ty, iw, { bold = true })
        if st.target then words(bb, "\u{2192} " .. HA.fmt(st.target) .. "\u{00B0}", face(16), ix + (bw or 0) + S(8), ty + bh - S(24), iw - (bw or 0) - S(8), { color = grey(0.6) }) end
        ty = ty + bh + S(2)
    end
    local lines = HB.houseLines(st, os.time())
    if not st then lines = { _("Open it to see how the house is.") } end
    for i, line in ipairs(lines) do
        if ty + S(18) > iy + ih then break end
        ty = ty + words(bb, line, face(15), ix, ty, iw, { bold = i == 1 and st and #st.open > 0 or nil }) + S(2)
    end
end

--- A card of a name and a few lines (the recipe box, the game board).
function Page:paintList(bb, x, y, w, h, t)
    local ix, iy, iw, ih = self:card(bb, x, y, w, h)
    local ty = iy + self:head(bb, ix, iy, iw, t.label, t.foot, nil, t)
    local lines = t.names or t.lines or {}
    if #lines == 0 then
        para(bb, t.id == "games" and _("Puzzles and games to play.") or _("Your recipes."), face(15), ix, ty, iw, iy + ih - ty, { color = grey(0.6) })
        return
    end
    for _i, line in ipairs(lines) do
        if ty + S(20) > iy + ih then break end
        ty = ty + words(bb, line, face(15), ix, ty, iw) + S(3)
    end
end

--- Read lately: the books in two columns, each its name, who wrote it and how far through; a tap opens it.
function Page:paintBooks(bb, x, y, w, h, t)
    local ix, iy, iw, ih = self:card(bb, x, y, w, h)
    t.hits = nil
    local ty = iy + self:head(bb, ix, iy, iw, t.label, _("All books"), nil, t)
    local cols = iw >= S(360) and 2 or 1
    local gap = S(14)
    local cw = math.floor((iw - (cols - 1) * gap) / cols)
    local row_h = S(44)
    local rows = math.max(1, math.floor((iy + ih - ty) / row_h))
    for i, b in ipairs(t.books) do
        local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
        if row >= rows then break end
        local bx, by = ix + col * (cw + gap), ty + row * row_h
        local pct_w = 0
        if b.percent then
            local _ph, used = words(bb, b.percent, face(14), bx, by + S(2), cw, { right = true, color = grey(0.6) }) -- luacheck: ignore
            pct_w = (used or 0) + S(8)
        end
        local th = words(bb, b.title, face(16), bx, by, cw - pct_w, { bold = true })
        words(bb, b.by, face(13), bx, by + th, cw, { color = grey(0.6) })
        local path = b.path
        hit(t, bx, by, cw, row_h - S(2), function() if self.open_book then self.open_book(path) end end)
    end
end

Page.PAINT = { book = "paintBook", calendar = "paintCalendar", paper = "paintPaper", notes = "paintNotes", house = "paintHouse",
    recipes = "paintList", games = "paintList", books = "paintBooks" }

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
    if self.house_bits then
        local hp = self.places.house
        self.house_bits.dimen = hp and Geom:new{ x = x + hp.x, y = y + hp.y, w = hp.w, h = hp.h } or nil
    end
    local C = cards()
    for _i, t in ipairs(self.things) do
        local pl = self.places[t.id]
        if pl then
            self:paintOne(bb, x, y, t)
            local tg = t.target
            if tg then
                tg._focus_rect = { x = x + pl.x, y = y + pl.y, w = pl.w, h = pl.h }
                if self.menu and self.menu._zen_home_focus_id == tg.id then
                    -- (the card the 5-way is on: a heavy line; white inside it on the dark card)
                    local fw = math.max(3, S(4))
                    bb:paintBorder(x + pl.x, y + pl.y, pl.w, pl.h, fw, BLACK, C.radius())
                    if t.id == "book" then bb:paintBorder(x + pl.x + fw, y + pl.y + fw, pl.w - 2 * fw, pl.h - 2 * fw, math.max(2, S(2)), WHITE, C.radius()) end
                end
            end
        end
    end
end

--- The house again (its refresher: a new answer from Home Assistant).
function Page:paintHouseBits(bb)
    if not (self.dimen and self.house_bits and self.house_bits.dimen) then return end
    for _i, t in ipairs(self.things) do
        if t.id == "house" then self:paintOne(bb, self.dimen.x, self.dimen.y, t) end
    end
end

local function open_thing(t, what)
    Log.info("home board: opened", what or t.id)
    local ok, err = pcall(what and t or t.open)
    if not ok then Log.warn("home board: opening", what or t.id, tostring(err)) end
end

--- A tap: what's under it opens (a card's own part first: a note, a book, Write).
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
