--[[
Home as a desk: one of the views of the Home tab (on Home: quick panel →
View → Desk, beside Bookshelf, the lists and Tiles; gzreader_homemenu.lua).
Home has its shelves unless Desk is chosen.

The shelf Home shows your books; the desk shows your day: the book you're
reading lies open on it, with today's paper, a pen tray (Quick note, Draw,
Journal), your latest sticky notes, a desk calendar, the game board, the
recipe box, the house's thermostat and a short shelf of books. Each is
something to tap (or reach with the 5-way, or its letter) and opens what it
is. A thing whose service isn't set up isn't on the desk; the rest close up.

- Desk.things(plugin, ctx): what's on the desk, with what each says and opens.
- Desk.layout(ids, w, h, s): where each goes (pure: tested in run_tests.lua).
- Desk.Page: the drawing. One of Home's rows (ZenOS's home_page.lua builds it
  as its only row when the setting is on: resolve_rows), so Home's own
  status bar, 5-way, letters and tab bar are as on the shelf Home.

In colour on a colour screen (a wooden desk, the notes' pad colours, the
calendar's red top); greys everywhere else. Nothing here is fetched: every
thing is drawn from what's already kept on the device.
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

local Desk = {
    ID = "gz_desk",
    SETTING = "gzreader_home_desk",
    NOTES = 2,          -- sticky notes on the desk (the pad of all of them is beside them)
    CHECK = 5,          -- seconds between looks at whether the day's files changed (Page:paintTo)
    EVENTS = 2,         -- events on the calendar's page
    -- how tall each band of the desk is, of what's there (Desk.layout)
    BANDS = {
        { id = "top", weight = 30, min = 150 },     -- the open book, the paper
        { id = "tray", weight = 9, min = 50 },      -- Note, Draw, Journal; the clock and the battery
        { id = "notes", weight = 21, min = 110 },   -- sticky notes, the calendar
        { id = "things", weight = 19, min = 100 },  -- game board, recipe box, house
        { id = "shelf", weight = 13, min = 70 },    -- a short shelf (Downloads), the card catalogue (Catalog)
    },
    -- a colour screen's colours; a grey screen's shade of each (0 white … 1 black)
    SHELF_BOOKS = 12,   -- books read lately on the shelf's spines (as many as fit)
    HOUSE_EVERY = 120,  -- seconds between asking Home Assistant while the desk is shown (and Wi-Fi is on)
    PAL = {
        desk = { "#d9b98a", 0.14 }, grain = { "#c9a674", 0.20 }, edge = { "#6e4d27", 0.65 },
        page = { "#fbfaf5", 0.0 }, ribbon = { "#b3261e", 0.75 }, shadow = { "#a98a5c", 0.32 },
        tray = { "#5a4022", 0.7 }, quick = { "#fbf0b8", 0.04 }, draw = { "#d5e2f3", 0.04 }, journal = { "#f6d3cb", 0.04 },
        note1 = { "#fbf0b8", 0.08 }, note2 = { "#cfe3d4", 0.0 }, note3 = { "#d5e2f3", 0.12 },
        cal_top = { "#b3261e", 0.9 }, felt = { "#1f6f4f", 0.6 }, tile = { "#f3e3c2", 0.05 },
        flipcase = { "#3b3b3b", 0.78 }, flipcard = { "#1d1d1d", 0.9 },
        cell1 = { "#5a5a5a", 0.62 }, cell2 = { "#3a3a3a", 0.74 }, cell3 = { "#2a2a2a", 0.82 }, cell4 = { "#1a1a1a", 0.9 },
        copper1 = { "#e8b07a", 0.22 }, copper2 = { "#c9874a", 0.36 }, copper3 = { "#a8692f", 0.48 }, copper4 = { "#7a4a20", 0.6 },
        terminal = { "#c8c8c8", 0.2 }, charge = { "#6bbf59", 0.1 }, card = { "#fbf8f0", 0.02 }, rule = { "#c0392b", 0.5 }, dial = { "#d9772b", 0.55 },
        heat = { "#d9621c", 0.55 }, cool = { "#2f7fb8", 0.45 },
        spines = { { "#2c4a7a", 0.75 }, { "#8c2f2a", 0.55 }, { "#2f6b4a", 0.65 }, { "#c9b27c", 0.25 }, { "#1f6f78", 0.6 },
            { "#b5632d", 0.45 }, { "#5a5a5a", 0.7 }, { "#6d4f8c", 0.6 }, { "#a8431f", 0.5 } },
    },
}

--- ZenOS's Home (its page's functions), or nil.
local function home_api()
    local ok, home = pcall(function() return require("common/shared_state").get(require("gzreader_tabs").zen(), "home") end)
    return ok and type(home) == "table" and home or nil
end

function Desk.enabled()
    local gs = rawget(_G, "G_reader_settings")
    return gs ~= nil and gs:isTrue(Desk.SETTING)
end

--- Whether the desk is the whole of Home: no tab bar on any page (ZenOS's navbar.lua asks), and a
--- close button at the top right of every page but Home (its status_bar.lua asks). So while the desk is on.
function Desk.fullScreen() return Desk.enabled() end

--- A page's close button: back to the desk (Home), as the tab bar's Home was.
function Desk.backToDesk()
    Log.info("home desk: back from a page")
    local open = rawget(_G, "__ZEN_UI_NAVBAR_OPEN_TAB")
    if type(open) == "function" then
        local ok, err = pcall(open, "home")
        if not ok then Log.warn("home desk: back to the desk:", tostring(err)) end
    end
    return true
end

--- Home as a desk, on or off; Home is drawn again.
function Desk.set(on)
    local gs = rawget(_G, "G_reader_settings")
    if not gs then return false end
    if on then gs:makeTrue(Desk.SETTING) else gs:makeFalse(Desk.SETTING) end
    Log.info("home: as a desk", on and "on" or "off")
    -- (the tab bar goes with the desk on, and is back with it off: Home is a page as tall as the
    -- screen less the bar, so it's closed and opened again as the Home tab opens it; the books' page
    -- under it gets its bar put in or taken out the same way)
    local ok, err = pcall(function()
        local Home = home_api()
        local reinject, open = rawget(_G, "__ZEN_UI_REINJECT_FM_NAVBAR"), rawget(_G, "__ZEN_UI_NAVBAR_OPEN_TAB")
        local at_home = Desk.atHome()
        if type(reinject) == "function" then reinject() end
        if at_home and Home and type(Home.closeAll) == "function" and type(open) == "function" then
            Home.closeAll(true)
            open("home")
        elseif Home and Home.rebuildActive then
            Home.rebuildActive()
        end
    end)
    if not ok then Log.warn("home desk: Home not drawn again:", tostring(err)) end
    return on == true
end

--- Whether Home is the tab shown (nothing over it): the quick panel's View offers Desk there.
function Desk.atHome()
    local Home = home_api()
    local ok, on = pcall(function() return Home ~= nil and type(Home.isActiveOnTop) == "function" and Home.isActiveOnTop() end)
    return ok and on == true
end

---------------------------------------------------------------- what's on the desk

local function plugin_of()
    local ok, FM = pcall(require, "apps/filemanager/filemanager")
    return ok and FM.instance and FM.instance.gzreader or nil
end

local function try(fn, ...)
    local ok, a = pcall(fn, ...)
    if ok then return a end
    Log.warn("home desk:", tostring(a))
    return nil
end

--- A book's place as "38%" (from 0.38, or 38).
function Desk.percent(v)
    v = tonumber(v)
    if not v then return nil end
    if v <= 1 then v = v * 100 end
    return math.floor(math.max(0, math.min(100, v)) + 0.5) .. "%"
end

--- The first words of a note for its sticky: its text without Markdown marks or its tags-only lines.
function Desk.noteText(m)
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

Desk.STORY = 420    -- bytes of the front page's story on the paper
Desk.RECIPES = 6    -- recipes named on the recipe box's card

--- How story `item` (the daily paper's) starts: its words on one line, cut at a word; nil with none.
function Desk.storyText(item)
    local text = type(item) == "table" and type(item.text) == "string" and item.text or ""
    text = text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    if text == "" then return nil end
    if #text <= Desk.STORY then return text end
    local cut = text:sub(1, Desk.STORY)
    -- (not through a UTF-8 character, then back to the last whole word)
    cut = cut:gsub("[\192-\255][\128-\191]*$", ""):gsub("%s+%S*$", "")
    return cut .. "…"
end

--- The first recipes of the saved list `list` (gzreader_mealie.lua's), by name: at most Desk.RECIPES.
function Desk.recipeNames(list)
    local out = {}
    for _i, r in ipairs(type(list) == "table" and type(list.items) == "table" and list.items or {}) do
        if #out >= Desk.RECIPES then break end
        local name = type(r) == "table" and type(r.name) == "string" and r.name:gsub("%c", " "):gsub("^%s+", ""):gsub("%s+$", "") or ""
        if name ~= "" then out[#out + 1] = name end
    end
    return out
end

--- What's on the desk: { { id, … what it says …, open = function }, … }, in the order
--- of the desk's places. `plugin`: GZreader; `ctx`: Home's row context (data, openBook).
--- A thing that isn't set up, or has nothing to say, isn't in the list.
function Desk.things(plugin, ctx)
    local out = {}
    local function add(t) out[#out + 1] = t end
    local function tab(id) return function() local open = rawget(_G, "__ZEN_UI_NAVBAR_OPEN_TAB"); if open then open(id) end end end

    -- the book you're reading (or a way to the books, with none yet)
    local book = ctx and ctx.data and type(ctx.data.getFeaturedBook) == "function"
        and try(function() return ctx.data:getFeaturedBook("recently_read", "default", false) end) or nil
    if book and book.path then
        add({ id = "book", title = book.title, by = book.authors, percent = Desk.percent(book.percent_finished or book.percent),
            cover = book.cover_bb, -- (Home's own picture of it: not ours to free)
            open = function() if ctx.openBook then ctx.openBook(book.path) end end })
    else
        add({ id = "book", title = _("No book open yet"), by = _("Your books are on the Downloads tab."), open = tab("books") })
    end
    -- the desk's clock and a battery: what Home's status bar said (the desk has none: Desk.fullScreen);
    -- a tap on either opens the menu the top of the screen opens
    local function clock_things()
        add({ id = "clock", open = function() Desk.openMenu() end })
        add({ id = "battery", open = function() Desk.openMenu() end })
    end
    local reading = book and book.path or nil
    if not plugin then
        clock_things()
        add({ id = "shelf", books = Desk.shelfBooks(ctx, reading), open = tab("books") })
        return out
    end

    -- today's paper
    local Daily = try(require, "gzreader_daily")
    if Daily and try(Daily.enabled, plugin) then
        local edition = try(Daily.load)
        local front = edition and try(Daily.front, edition, 1) or {}
        local n = edition and try(Daily.count, edition) or 0
        add({ id = "paper", headline = front[1] and front[1].title or _("No paper yet"),
            story = front[1] and Desk.storyText(front[1].item) or nil, -- (how the front page's story starts)
            foot = n > 0 and T(_("%1 stories"), n) or nil,
            open = function() require("gzreader_dailyscreen").show(plugin) end })
    end

    -- Memos: the pen tray and the latest notes
    local Notes = try(require, "gzreader_notes")
    local memos_on = Notes and try(function() return Notes.client(plugin):isConnected() end)
    if memos_on then
        -- (a new note on a page of its own: its words typed; the sticky note to scribble on is the quick panel's)
        add({ id = "quick", label = _("Write"), open = function() Notes.edit(plugin, nil) end })
        if try(Notes.canDraw, plugin) then add({ id = "draw", label = _("Draw"), open = function() Notes.draw(plugin) end }) end
        add({ id = "journal", label = _("Journal"), open = function() Notes.journal(plugin) end })
    end
    clock_things()
    if memos_on then
        -- (the Notes tab's own list when it's been opened: newer than the file)
        local list = type(Notes.notes) == "table" and #Notes.notes > 0 and Notes.notes or nil
        if not list then
            local cache = try(function() return require("gzreader_memos").loadCache() end)
            list = cache and type(cache.notes) == "table" and cache.notes or {}
        end
        local k = 0
        for _i, m in ipairs(list) do
            if k >= Desk.NOTES then break end
            local words = type(m) == "table" and not m.archived and not m.parent and Desk.noteText(m) or ""
            if words ~= "" then
                k = k + 1
                add({ id = "note" .. k, text = words, open = function() Notes.showNote(plugin, m) end })
            end
        end
        if k == 0 then add({ id = "note1", text = _("Your notes will be here."), open = function() Notes.show(plugin) end }) end
        -- the pad they come off: all of them (the Notes page; with no tab bar, the way to it: Desk.fullScreen)
        local count = 0
        for _i, m in ipairs(list) do if type(m) == "table" and not m.archived and not m.parent then count = count + 1 end end
        add({ id = "allnotes", label = _("All notes"), foot = count == 1 and _("1 note") or count > 1 and T(_("%1 notes"), count) or nil,
            open = function() Notes.show(plugin) end })
    end

    -- the calendar
    local Cal = try(require, "gzreader_calendar")
    if Cal and try(Cal.hasSources, plugin) then
        Cal.plugin = plugin
        if not Cal.events then pcall(Cal.loadCache) end
        local now = os.time()
        local lines = {}
        for _i, ev in ipairs(try(Cal.upcoming, Cal.events or {}, now, Desk.EVENTS, 2) or {}) do
            lines[#lines + 1] = (try(Cal.cardWhen, ev, now) or "") .. "  " .. tostring(ev.title or "")
        end
        add({ id = "calendar", month = os.date("%B", now), day = tostring(tonumber(os.date("%d", now))), weekday = os.date("%A", now),
            lines = lines, open = function() Cal.show(plugin) end })
    end

    -- the game board, the recipe box, the house
    local Board = try(require, "gzreader_gameboard")
    if Board and try(Board.enabled, plugin) then
        add({ id = "games", label = _("Game board"), open = function() require("gzreader_gameboardscreen").show(plugin) end })
    end
    local Recipes = try(require, "gzreader_recipes")
    if Recipes and try(function() return Recipes.client(plugin):isConnected() end) then
        local list = try(function() return require("gzreader_mealie").loadList() end)
        local n = list and (list.total or #list.items) or nil
        add({ id = "recipes", label = _("Recipe box"), foot = n and n > 0 and T(_("%1 recipes"), n) or nil,
            names = Desk.recipeNames(list), -- (the first few recipes of the box, as they're listed)
            open = function() Recipes.show(plugin) end })
    end
    local House = try(require, "gzreader_house")
    if House and try(function() return House.client(plugin):isConnected() end) then
        -- (how the house is: the last kept, asked for again while the desk is shown: Desk.houseTick)
        add({ id = "house", label = _("House"), status = Desk.houseStatus(try(function() return require("gzreader_homeassistant").loadCache() end)),
            open = function() House.show(plugin) end })
    end

    -- the shelf: the books read lately (a tap on a spine opens it), Downloads at its end
    add({ id = "shelf", label = _("Downloads"), books = Desk.shelfBooks(ctx, reading), open = tab("books") })
    -- the Catalog (Grimmory, Plex, audiobooks…): a card catalogue beside the shelf
    -- (there whenever GZreader can open it: on a device the handler is wrapped, so it isn't always a plain function)
    if plugin.onShowGrimmoryLibrary ~= nil then
        add({ id = "catalog", label = _("Catalog"), open = function() plugin:onShowGrimmoryLibrary() end })
    end

    return out
end

--- The books read lately for the shelf (Home's own list, newest first), but the one
--- open on the desk: { { path, title, by } }, at most SHELF_BOOKS. Nothing when Home can't say.
function Desk.shelfBooks(ctx, except)
    local data = ctx and ctx.data
    if not (data and type(data.getBooksForStripPage) == "function") then return {} end
    local ok, list = pcall(data.getBooksForStripPage, data, "recently_read", Desk.SHELF_BOOKS + 1, "default", "gz_desk", 0)
    local out = {}
    for _i, b in ipairs(ok and type(list) == "table" and list or {}) do
        if type(b) == "table" and b.path and b.path ~= except and #out < Desk.SHELF_BOOKS then
            local title = b.title or (tostring(b.path):match("([^/]+)%.[^./]*$")) or b.path
            out[#out + 1] = { path = b.path, title = tostring(title), by = b.authors }
        end
    end
    return out
end

--- How the house is, from Home Assistant's list as kept (gzreader_homeassistant.lua's
--- rooms and devices): the thermostat (now, the target, heating or cooling), how many
--- lights are on, what's unlocked or open, what's playing; `at` when it was asked. Pure.
function Desk.houseStatus(house)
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
function Desk.houseLines(st, now)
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
function Desk.houseSig(st)
    if not st then return "" end
    return table.concat({ tostring(st.temp), tostring(st.target), tostring(st.action), tostring(st.off), st.lit, st.lights, st.locks,
        table.concat(st.open, "|"), tostring(st.playing) }, ";")
end

--- The minute's tick while the desk is shown: Home Assistant asked again every HOUSE_EVERY
--- seconds, only while Wi-Fi is on already (the desk never turns it on), in the background;
--- the card is drawn again when what it shows changed (Home's refresher, keyed "gz_house").
function Desk.houseTick(plugin, now)
    now = now or os.time()
    if Desk.house_fetching or (Desk.house_asked and now - Desk.house_asked < Desk.HOUSE_EVERY) then return false end
    local okh, House = pcall(require, "gzreader_house")
    if not okh or not plugin or not pcall(function() assert(House.client(plugin):isConnected()) end) then return false end
    if House.noWifi() then return false end
    local okn, connected = pcall(function() return require("gzreader_net").connected() end)
    if not (okn and connected) then return false end
    Desk.house_asked, Desk.house_fetching = now, true
    local client = House.client(plugin)
    require("gzreader_async").run(nil, function() return client:fetch() end, function(house, err)
        Desk.house_fetching = false
        if not house then
            Log.info("home desk: the house not updated:", tostring(err))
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

--- What can be taken off the desk (a hold on it: Desk.editMenu), in the order they lie: each
--- with the things it stands for. The shelf (Downloads) and the Catalog stay: with no tab bar
--- they're the way to your books.
Desk.PARTS = {
    { id = "book", label = _("The book you're reading"), ids = { "book" } },
    { id = "paper", label = _("Daily paper"), ids = { "paper" } },
    { id = "quick", label = _("Write"), ids = { "quick" } },
    { id = "draw", label = _("Draw"), ids = { "draw" } },
    { id = "journal", label = _("Journal"), ids = { "journal" } },
    { id = "clock", label = _("Clock"), ids = { "clock" } },
    { id = "battery", label = _("Battery"), ids = { "battery" } },
    { id = "notes", label = _("Sticky notes"), ids = { "note1", "note2", "note3" } },
    { id = "allnotes", label = _("All notes"), ids = { "allnotes" } },
    { id = "calendar", label = _("Calendar"), ids = { "calendar" } },
    { id = "games", label = _("Game board"), ids = { "games" } },
    { id = "recipes", label = _("Recipe box"), ids = { "recipes" } },
    { id = "house", label = _("House"), ids = { "house" } },
}
Desk.HIDDEN = "gzreader_desk_hidden"

--- The parts taken off the desk: { [part id] = true }.
function Desk.hidden()
    local gs = rawget(_G, "G_reader_settings")
    local v = gs and gs:readSetting(Desk.HIDDEN)
    return type(v) == "table" and v or {}
end

function Desk.setHidden(part, hide)
    local gs = rawget(_G, "G_reader_settings")
    if not gs then return end
    local v = {}
    for k, on in pairs(Desk.hidden()) do v[k] = on end
    v[part] = hide and true or nil
    gs:saveSetting(Desk.HIDDEN, v)
end

--- The part a thing belongs to (note2 → notes), or nil for one that always stays.
function Desk.partOf(id)
    for _i, p in ipairs(Desk.PARTS) do
        for _j, x in ipairs(p.ids) do if x == id then return p.id end end
    end
    return nil
end

--- `things` without those whose part is taken off the desk.
function Desk.shown(things, hidden)
    hidden = hidden or Desk.hidden()
    local out = {}
    for _i, t in ipairs(things) do
        local part = Desk.partOf(t.id)
        if not (part and hidden[part]) then out[#out + 1] = t end
    end
    return out
end

--- The parts this Kindle's desk has (from `things`, everything it can show), in the desk's order.
function Desk.partsOf(things)
    local present = {}
    for _i, t in ipairs(things) do local part = Desk.partOf(t.id); if part then present[part] = true end end
    local out = {}
    for _i, p in ipairs(Desk.PARTS) do if present[p.id] then out[#out + 1] = p end end
    return out
end

--- A hold on the desk: "On the desk", each part with ✓ when it's there; a tap takes it off or
--- puts it back (only its own button drawn again); Done draws the desk again.
function Desk.editMenu(things)
    local ButtonDialog = require("ui/widget/buttondialog")
    local UIManager = require("ui/uimanager")
    local parts = Desk.partsOf(things)
    local hidden = {}
    for k, v in pairs(Desk.hidden()) do hidden[k] = v end
    local changed = false
    local function text(p) return (hidden[p.id] and "" or "\u{2713} ") .. p.label end
    local dialog
    local rows, row = {}, {}
    for i, p in ipairs(parts) do
        local bid = "gz_desk_" .. p.id
        row[#row + 1] = { id = bid, text = text(p), callback = function()
            hidden[p.id] = not hidden[p.id] or nil
            Desk.setHidden(p.id, hidden[p.id])
            changed = true
            Log.info("home desk:", p.id, hidden[p.id] and "taken off" or "put back")
            local btn = dialog and dialog:getButtonById(bid)
            if btn then
                btn:setText(text(p), btn.width)
                UIManager:setDirty(dialog, function() return "ui", btn.dimen end)
            end
        end }
        if #row == 2 or i == #parts then rows[#rows + 1] = row; row = {} end
    end
    local function done()
        UIManager:close(dialog)
        if changed then
            local home = home_api()
            if home and home.rebuildActive then pcall(home.rebuildActive) end
        end
    end
    rows[#rows + 1] = { { text = _("Done"), callback = done } }
    dialog = ButtonDialog:new{ title = _("On the desk"), title_align = "center", buttons = rows,
        tap_close_callback = function() if changed then local home = home_api(); if home and home.rebuildActive then pcall(home.rebuildActive) end end end }
    UIManager:show(dialog)
    return dialog
end

--- The menu a tap at the top of the screen opens (the desk's clock and battery open it: with no
--- status bar there, the book and the paper reach the top of the screen).
function Desk.openMenu()
    local ok, fm = pcall(function() return require("apps/filemanager/filemanager").instance end)
    if ok and fm and fm.menu and type(fm.menu.onShowMenu) == "function" then
        local ok2, err = pcall(fm.menu.onShowMenu, fm.menu)
        if not ok2 then Log.warn("home desk: the menu not opened:", tostring(err)) end
        return ok2
    end
    return false
end

--- The time as the desk's clock shows it: "5:07 PM", or "17:07" with a 24-hour clock.
function Desk.timeText(now, twelve)
    local t = os.date("*t", now)
    if not twelve then return string.format("%d:%02d", t.hour, t.min) end
    local h = t.hour % 12
    return string.format("%d:%02d %s", h == 0 and 12 or h, t.min, t.hour < 12 and "AM" or "PM")
end

--- The battery: → how full (0 … 100, nil when the device doesn't say), whether it's charging.
function Desk.battery()
    local ok, level, charging = pcall(function()
        local power = Device:getPowerDevice()
        return power:getCapacity(), power:isCharging() or (power.isCharged and power:isCharged()) or false
    end)
    if not ok then return nil, false end
    level = tonumber(level)
    return level and math.max(0, math.min(100, math.floor(level + 0.5))) or nil, charging == true
end

--- A mark of what the desk is drawn from (when the notes', the calendar's and the
--- paper's files were last written): the desk is drawn again when it changes.
function Desk.signature()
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

--- Where the desk's things go on a w x h desk (pure). `ids`: the things there are
--- (Desk.things' ids, in any order); `s`: one scaled pixel's worth (S(1); 1 in tests).
--- → { [id] = { x, y, w, h, row, col } }: bands down the desk (Desk.BANDS), each
--- shared by what's in it; a band with nothing in it gives its room to the others.
function Desk.layout(ids, w, h, s)
    s = s or 1
    local has = {}
    for _i, id in ipairs(ids or {}) do has[id] = true end
    local m, gap = math.floor(12 * s), math.floor(12 * s)
    local rows = {
        top = {}, tray = {}, notes = {}, things = {}, shelf = {},
    }
    -- (who shares each band, left to right, and how much of its width each takes)
    if has.book then rows.top[#rows.top + 1] = { "book", has.paper and 0.54 or 1 } end
    if has.paper then rows.top[#rows.top + 1] = { "paper", has.book and 0.46 or 1 } end
    for _i, id in ipairs({ "quick", "draw", "journal" }) do if has[id] then rows.tray[#rows.tray + 1] = { id, 1 } end end
    -- (the clock and the battery stand at the tray's right)
    if has.clock then rows.tray[#rows.tray + 1] = { "clock", 0.8 } end
    if has.battery then rows.tray[#rows.tray + 1] = { "battery", 1.1 } end
    for _i, id in ipairs({ "note1", "note2", "note3" }) do if has[id] then rows.notes[#rows.notes + 1] = { id, 1 } end end
    if has.allnotes then rows.notes[#rows.notes + 1] = { "allnotes", 1 } end
    if has.calendar then rows.notes[#rows.notes + 1] = { "calendar", 1.05 } end
    for _i, id in ipairs({ "games", "recipes", "house" }) do if has[id] then rows.things[#rows.things + 1] = { id, 1 } end end
    if has.shelf then rows.shelf[#rows.shelf + 1] = { "shelf", has.catalog and 0.7 or 1 } end
    if has.catalog then rows.shelf[#rows.shelf + 1] = { "catalog", has.shelf and 0.3 or 1 } end
    local bands, total = {}, 0
    for _i, b in ipairs(Desk.BANDS) do
        if #rows[b.id] > 0 then
            bands[#bands + 1] = b
            total = total + b.weight
        end
    end
    local out = {}
    if #bands == 0 then return out end
    local room = h - 2 * m - (#bands - 1) * gap
    local y = m
    for r, b in ipairs(bands) do
        -- (the last band takes what's left, so the desk is filled to the pixel)
        local bh = r == #bands and (h - m - y) or math.floor(room * b.weight / total)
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

local Page = InputContainer:extend{ w = 0, h = 0, things = nil, places = nil, menu = nil, colour = false }

function Page:getSize() return Geom:new{ w = self.w, h = self.h } end

--- A colour of the desk's palette, to paint with: { color, rgb } (rgb: use the RGB painters).
function Page:ink(pal)
    if self.colour then
        local r, g, b = pal[1]:match("^#(%x%x)(%x%x)(%x%x)$")
        return Blitbuffer.ColorRGB32(tonumber(r, 16), tonumber(g, 16), tonumber(b, 16), 0xFF), true
    end
    return pal[2] <= 0 and Blitbuffer.COLOR_WHITE or Blitbuffer.gray(pal[2]), false
end

function Page:fill(bb, x, y, w, h, pal)
    if w <= 0 or h <= 0 then return end
    local c, rgb = self:ink(pal)
    if rgb then bb:paintRectRGB32(x, y, w, h, c) else bb:paintRect(x, y, w, h, c) end
end

local function frame(bb, x, y, w, h, t)
    t = t or math.max(1, S(1))
    bb:paintRect(x, y, w, t, Blitbuffer.COLOR_BLACK)
    bb:paintRect(x, y + h - t, w, t, Blitbuffer.COLOR_BLACK)
    bb:paintRect(x, y, t, h, Blitbuffer.COLOR_BLACK)
    bb:paintRect(x + w - t, y, t, h, Blitbuffer.COLOR_BLACK)
end

--- A sheet of paper lying on the desk: its shadow, itself, a thin edge.
function Page:sheet(bb, x, y, w, h, pal)
    self:fill(bb, x + S(3), y + S(4), w, h, Desk.PAL.shadow)
    self:fill(bb, x, y, w, h, pal or Desk.PAL.page)
    frame(bb, x, y, w, h)
end

--- One line of words at (x, y), no wider than `max_w`; → its height.
local function words(bb, str, face, x, y, max_w, opts)
    if max_w < S(8) or not str or str == "" then return 0 end
    opts = opts or {}
    local TextWidget = require("ui/widget/textwidget")
    local t = TextWidget:new{ text = str, face = face, bold = opts.bold, max_width = max_w, fgcolor = opts.color }
    local sz = t:getSize()
    local tx = opts.centre and (x + math.floor((max_w - sz.w) / 2)) or x
    t:paintTo(bb, tx, y)
    t:free()
    return sz.h
end

--- Words wrapped in a box max_w x max_h at (x, y), cut off with an ellipsis; → its height.
local function para(bb, str, face, x, y, max_w, max_h, bg, opts)
    if max_w < S(20) or max_h < S(10) or not str or str == "" then return 0 end
    opts = opts or {}
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local t = TextBoxWidget:new{ text = str, face = face, bold = opts.bold, width = max_w, bgcolor = bg,
        alignment = opts.centre and "center" or "left" }
    local line = t:getLineHeight()
    if t:getSize().h > max_h then
        t:free()
        local lines = math.max(1, math.floor(max_h / line))
        t = TextBoxWidget:new{ text = str, face = face, bold = opts.bold, width = max_w, bgcolor = bg, height = lines * line,
            height_adjust = true, height_overflow_show_ellipsis = true, alignment = opts.centre and "center" or "left" }
    end
    local hgt = t:getSize().h
    t:paintTo(bb, x, y)
    t:free()
    return hgt
end

local function face(size, serif) return Font:getFace(serif and "infofont" or "cfont", size) end
local function hand(size) return require("gzreader_sticky").hand(size) end

--- The book's cover made to fit max_w x max_h (kept for the page; freed with it), or nil.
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

--- The open book: its cover on the left page (its name there when it has none), on the
--- right its name, who wrote it, how far you are and Continue.
function Page:paintBook(bb, x, y, w, h, t)
    local P = Desk.PAL
    local bg = self:ink(P.page)
    self:sheet(bb, x, y, w, h)
    local mid = x + math.floor(w / 2)
    bb:paintRect(mid, y + S(2), math.max(1, S(1)), h - S(4), Blitbuffer.gray(0.45))
    local pad = S(12)
    local lw = math.floor(w / 2) - pad - S(12)
    local cover = self:coverFor(t, lw, h - 2 * pad)
    if cover then
        local cx = x + pad + math.floor((lw - cover:getWidth()) / 2)
        local cy = y + pad + math.floor((h - 2 * pad - cover:getHeight()) / 2)
        bb:blitFrom(cover, cx, cy, 0, 0, cover:getWidth(), cover:getHeight())
        frame(bb, cx, cy, cover:getWidth(), cover:getHeight())
    elseif t.percent then
        para(bb, t.title, face(22), x + pad, y + pad + S(10), lw, h - 2 * pad - S(10), bg, { bold = true, centre = true })
    else
        -- (no book yet: a page of faint lines, waiting)
        for ly = y + pad + S(14), y + h - pad - S(8), S(16) do bb:paintRect(x + pad, ly, lw, 1, Blitbuffer.gray(0.25)) end
    end
    -- the ribbon down the gutter
    self:fill(bb, mid - S(7), y - S(6), S(14), h + S(14), P.ribbon)
    frame(bb, mid - S(7), y - S(6), S(14), h + S(14))
    local rx = mid + S(16)
    local rw = x + w - pad - rx
    local started = t.percent and t.percent ~= "0%"
    local foot_h = S(26) + (started and S(44) or 0)
    local ty = y + pad
    ty = ty + words(bb, t.percent and _("NOW READING") or _("YOUR BOOKS"), face(12), rx, ty, rw, { color = Blitbuffer.gray(0.6) }) + S(4)
    ty = ty + para(bb, t.title, face(21), rx, ty, rw, math.max(S(24), math.floor((h - 2 * pad - foot_h) * 0.62)), bg, { bold = true }) + S(4)
    para(bb, t.by, face(15), rx, ty, rw, math.max(0, y + h - pad - foot_h - ty), bg)
    local fy = y + h - pad - S(22)
    if started then
        -- how far through it: the number, and a line
        local by = fy - S(40)
        local pw = words(bb, t.percent, face(22), rx, by, rw, { bold = true })
        bb:paintRect(rx, by + pw + S(3), rw, S(5), Blitbuffer.gray(0.2))
        bb:paintRect(rx, by + pw + S(3), math.floor(rw * math.min(1, (tonumber(t.percent:match("%d+")) or 0) / 100)), S(5), Blitbuffer.COLOR_BLACK)
    end
    words(bb, not t.percent and _("Open Downloads") or (started and _("Continue reading") or _("Start reading")), face(15), rx, fy, rw, { bold = true })
end

function Page:paintPaper(bb, x, y, w, h, t)
    local bg = self:ink(Desk.PAL.page)
    self:sheet(bb, x, y, w, h)
    local pad = S(10)
    local ty = y + pad
    ty = ty + words(bb, _("The Daily Paper"), face(19), x + pad, ty, w - 2 * pad, { bold = true, centre = true }) + S(3)
    bb:paintRect(x + pad, ty, w - 2 * pad, math.max(2, S(2)), Blitbuffer.COLOR_BLACK)
    ty = ty + S(8)
    local foot_h = t.foot and S(24) or 0
    local room = y + h - pad - foot_h - ty
    ty = ty + para(bb, t.headline, face(17), x + pad, ty, w - 2 * pad, math.floor(room * 0.6), bg, { bold = true }) + S(8)
    local left = y + h - pad - foot_h - S(4) - ty
    if t.story and left >= S(30) then
        -- how the story starts, in the paper's own type
        para(bb, t.story, face(13, true), x + pad, ty, w - 2 * pad, left, bg)
    else
        -- no words to show (or no room): two columns of grey lines, as newsprint
        local col_w = math.floor((w - 2 * pad - S(10)) / 2)
        for ly = ty, y + h - pad - foot_h - S(4), S(9) do
            bb:paintRect(x + pad, ly, col_w, math.max(1, S(2)), Blitbuffer.gray(0.3))
            bb:paintRect(x + pad + col_w + S(10), ly, col_w, math.max(1, S(2)), Blitbuffer.gray(0.3))
        end
    end
    if t.foot then words(bb, t.foot, face(13), x + pad, y + h - pad - S(18), w - 2 * pad, { bold = true, color = Blitbuffer.gray(0.75) }) end
end

--- What stands for each of the tray's three, drawn in a box a x a at (ox, oy):
--- Quick note a sticky note, Draw a pen, Journal a journal.
function Page:paintTrayThing(bb, id, ox, oy, a)
    local P = Desk.PAL
    local black = Blitbuffer.COLOR_BLACK
    local line = math.max(1, S(1))
    if id == "quick" then
        -- a sticky note: a square of yellow paper, a strip of tape, two lines of writing, a corner curling up
        local n = math.floor(a * 0.86)
        local nx, ny = ox + math.floor((a - n) / 2), oy + a - n
        self:fill(bb, nx + S(2), ny + S(3), n, n, P.shadow)
        self:fill(bb, nx, ny, n, n, P.quick)
        frame(bb, nx, ny, n, n)
        local tw = math.floor(n * 0.4)
        bb:paintRect(nx + math.floor((n - tw) / 2), ny - math.floor(n * 0.08), tw, math.max(S(3), math.floor(n * 0.16)), Blitbuffer.gray(0.3))
        for k = 0, 1 do
            bb:paintRect(nx + math.floor(n * 0.16), ny + math.floor(n * (0.38 + 0.2 * k)), math.floor(n * (0.66 - 0.2 * k)), math.max(line, S(2)), Blitbuffer.gray(0.6))
        end
        local c = math.floor(n * 0.2)
        self:fill(bb, nx + n - c, ny + n - c, c, c, P.shadow)
        frame(bb, nx + n - c, ny + n - c, c, c)
    elseif id == "draw" then
        -- a pen lying across: its barrel, a band, the clip, and the point narrowing in steps
        local ph = math.max(S(6), math.floor(a * 0.2))
        local py = oy + math.floor((a - ph) / 2)
        local body = math.floor(a * 0.72)
        self:fill(bb, ox, py, body, ph, P.spines[1])
        frame(bb, ox, py, body, ph)
        bb:paintRect(ox + math.floor(body * 0.3), py, math.max(S(3), math.floor(a * 0.05)), ph, black)       -- (the band)
        bb:paintRect(ox + S(2), py - math.max(S(2), math.floor(ph * 0.3)), math.floor(body * 0.26), math.max(line, S(2)), black) -- (the clip)
        local steps, nib = 4, a - body
        for k = 0, steps - 1 do
            local sh = math.max(line, math.floor(ph * (steps - k) / (steps + 1)))
            bb:paintRect(ox + body + math.floor(nib * k / steps), py + math.floor((ph - sh) / 2), math.ceil(nib / steps), sh, k == steps - 1 and black or Blitbuffer.gray(0.55))
        end
    else
        -- a journal: a closed book, its spine, a plate on the cover, the band that keeps it shut
        local bw = math.floor(a * 0.78)
        local bx = ox + math.floor((a - bw) / 2)
        self:fill(bb, bx + S(2), oy + S(3), bw, a, P.shadow)
        self:fill(bb, bx, oy, bw, a, P.ribbon)
        frame(bb, bx, oy, bw, a, math.max(line, S(2)))
        bb:paintRect(bx, oy, math.max(S(4), math.floor(bw * 0.14)), a, black)                                   -- (the spine)
        local pw, ph = math.floor(bw * 0.46), math.max(S(6), math.floor(a * 0.2))
        local px, py = bx + math.floor(bw * 0.27), oy + math.floor(a * 0.2)
        bb:paintRect(px, py, pw, ph, Blitbuffer.COLOR_WHITE)
        frame(bb, px, py, pw, ph)
        bb:paintRect(bx + bw - math.max(S(5), math.floor(bw * 0.16)), oy, math.max(line, S(2)), a, black)       -- (the band)
    end
end

function Page:paintTrayButton(bb, x, y, w, h, t)
    local P = Desk.PAL
    -- (each stands in the tray: the tray's wood round it, the desk's felt under it)
    self:fill(bb, x - S(4), y - S(4), w + S(8), h + S(8), P.tray)
    frame(bb, x - S(4), y - S(4), w + S(8), h + S(8))
    self:fill(bb, x, y, w, h, P.page)
    frame(bb, x, y, w, h)
    -- the thing itself at the left (a sticky note, a pen, a journal), its name beside it
    local pad = math.max(S(5), math.floor(h * 0.14))
    local a = math.max(S(16), math.min(h - 2 * pad, math.floor(w * 0.36)))
    self:paintTrayThing(bb, t.id, x + pad + S(2), y + math.floor((h - a) / 2), a)
    local tx = x + pad + a + S(12)
    words(bb, t.label, face(17), tx, y + math.floor((h - S(22)) / 2), x + w - S(6) - tx, { bold = true })
end

--- The desk's clock: a flip clock. A dark case on two feet, two flap cards (the hour, the
--- minutes) with pale figures, a hinge line across each with its pins, AM or PM small in the
--- case's corner on a 12-hour clock.
function Page:paintClock(bb, x, y, w, h, _t)
    local P = Desk.PAL
    local black = Blitbuffer.COLOR_BLACK
    local gs = rawget(_G, "G_reader_settings")
    local text = Desk.timeText(os.time(), gs and gs:isTrue("twelve_hour_clock"))
    local hour, minute, half = Desk.flipCards(text)
    local ch, foot = Desk.clockCase(w, h)
    local cw = w - S(6)
    local cx, cy = x + math.floor((w - cw) / 2), y + math.floor((h - ch - foot) / 2)
    local r = math.max(S(4), math.floor(ch * 0.16))
    for _i, fx in ipairs({ cx + math.floor(cw * 0.1), cx + cw - math.floor(cw * 0.1) - S(14) }) do
        self:fill(bb, fx, cy + ch - S(2), S(14), foot + S(2), P.flipcase)
    end
    -- (its shadow, its case: rounded)
    local function rounded(rx, ry, rw, rh, rr, pal)
        local c, rgb = self:ink(pal)
        if rgb and bb.paintRoundedRectRGB32 then bb:paintRoundedRectRGB32(rx, ry, rw, rh, c, rr) else bb:paintRoundedRect(rx, ry, rw, rh, c, rr) end
    end
    rounded(cx + S(3), cy + S(4), cw, ch, r, P.shadow)
    rounded(cx, cy, cw, ch, r, P.flipcase)
    bb:paintBorder(cx, cy, cw, ch, math.max(2, S(2)), black, r)
    -- the two cards, alike (a 24-hour clock's hour has two figures too)
    local m = math.max(S(5), math.floor(ch * 0.12))
    local gap = math.max(S(4), math.floor(cw * 0.04))
    local inner_w = cw - 2 * m - gap
    local hw = math.floor(inner_w / 2)
    local mw = inner_w - hw
    local card_h = ch - 2 * m - (half ~= "" and S(4) or 0)
    local cards = { { cx + m, hw, hour }, { cx + m + hw + gap, mw, minute } }
    local TextWidget = require("ui/widget/textwidget")
    -- (the largest figures that fit the minutes' card: the hour's the same size)
    local size = 13
    for _i, sz in ipairs({ 60, 52, 46, 40, 34, 30, 26, 22, 19, 16, 13 }) do
        local probe = TextWidget:new{ text = "88", face = face(sz), bold = true }
        local ps = probe:getSize()
        probe:free()
        if ps.w <= mw - S(8) and ps.h <= card_h + S(2) then size = sz; break end
    end
    for _i, c in ipairs(cards) do
        local kx, kw, figures = c[1], c[2], c[3]
        rounded(kx, cy + m, kw, card_h, math.max(S(3), math.floor(r / 2)), P.flipcard)
        local t = TextWidget:new{ text = figures, face = face(size), bold = true, fgcolor = Blitbuffer.gray(0.06) }
        local sz = t:getSize()
        t:paintTo(bb, kx + math.floor((kw - sz.w) / 2), cy + m + math.floor((card_h - sz.h) / 2))
        t:free()
        -- the hinge: a line across the card's middle, a pin at each end
        local hy = cy + m + math.floor(card_h / 2)
        self:fill(bb, kx, hy - math.max(1, S(1)), kw, math.max(2, S(2)), P.flipcase)
        local pin = math.max(S(2), math.floor(card_h * 0.05))
        bb:paintRect(kx - pin, hy - pin, 2 * pin, 2 * pin, Blitbuffer.gray(0.45))
        bb:paintRect(kx + kw - pin, hy - pin, 2 * pin, 2 * pin, Blitbuffer.gray(0.45))
    end
    if half ~= "" then
        local t = TextWidget:new{ text = half, face = face(10), bold = true, fgcolor = Blitbuffer.gray(0.15) }
        local sz = t:getSize()
        t:paintTo(bb, cx + cw - m - sz.w, cy + ch - sz.h - math.max(S(1), math.floor(m / 4)))
        t:free()
    end
end

--- The battery: an AA cell lying on the desk. Its dark wrapper shaded round (a light band near
--- its top), a copper top and its terminal at the right, a window in the wrapper showing the
--- charge (red at 15% and under), the percent printed on the wrapper; a lead plugged into its
--- terminal while it charges.
function Page:paintBattery(bb, x, y, w, h, _t)
    local P = Desk.PAL
    local black = Blitbuffer.COLOR_BLACK
    local level, charging = Desk.battery()
    local nub = math.max(S(4), math.floor(w * 0.05))
    local lead = charging and math.max(S(8), math.floor(w * 0.08)) or 0
    local room = w - nub - lead - S(8)
    -- as tall as the clock's case beside it (the owner, 2026-12-01), its top level with the case's
    local cpl = self.places and self.places.clock
    local ch, foot = Desk.clockCase(cpl and cpl.w or w, h)
    local bh = cpl and ch or math.max(S(20), math.min(math.floor(h * 0.62), math.floor(room * 0.42)))
    bh = math.min(bh, math.floor(room / 1.8)) -- (a cell no stubbier than that)
    local bw = math.min(room, math.floor(bh * 2.4))
    local bx = x + math.floor((w - bw - nub - lead) / 2)
    local by = y + math.floor((h - (cpl and ch or bh) - (cpl and foot or 0)) / 2) + math.floor(((cpl and ch or bh) - bh) / 2)
    local cop = math.max(S(10), math.floor(bw * 0.26))
    local body = bw - cop
    -- (its shadow on the desk, under it)
    self:fill(bb, bx + S(3), by + bh - S(2), bw, S(6), P.shadow)
    -- the wrapper and the copper top, each shaded as a cylinder: bands from its top down
    local function cylinder(cx, cw, shades)
        local n = #shades
        for i, pal in ipairs(shades) do
            local y0 = by + math.floor(bh * (i - 1) / n)
            local y1 = by + math.floor(bh * i / n)
            self:fill(bb, cx, y0, cw, y1 - y0, pal)
        end
    end
    cylinder(bx, body, { P.cell2, P.cell1, P.cell2, P.cell3, P.cell3, P.cell4 })
    cylinder(bx + body, cop, { P.copper2, P.copper1, P.copper2, P.copper3, P.copper3, P.copper4 })
    frame(bb, bx, by, bw, bh, math.max(1, S(1.5)))
    bb:paintRect(bx + body, by, math.max(1, S(1.5)), bh, black)
    -- the terminal
    local th = math.max(S(6), math.floor(bh * 0.36))
    self:fill(bb, bx + bw, by + math.floor((bh - th) / 2), nub, th, P.terminal)
    frame(bb, bx + bw, by + math.floor((bh - th) / 2), nub, th)
    -- the window: the charge through the wrapper
    local wx, ww = bx + math.floor(body * 0.1), math.floor(body * 0.8)
    local wy, wh = by + math.floor(bh * 0.2), math.max(S(5), math.floor(bh * 0.22))
    bb:paintRect(wx, wy, ww, wh, black)
    local full = math.floor((ww - 2 * S(1)) * (level or 0) / 100)
    if full > 0 then self:fill(bb, wx + S(1), wy + S(1), full, wh - 2 * S(1), (level or 0) <= 15 and P.ribbon or P.charge) end
    bb:paintRect(wx, wy, ww, math.max(1, S(1)), Blitbuffer.gray(0.6))
    -- the percent printed on the wrapper
    local TextWidget = require("ui/widget/textwidget")
    local label = level and (tostring(level) .. "%") or "–"
    local lh = by + bh - (wy + wh)
    local t = TextWidget:new{ text = label, face = face(math.max(10, math.min(16, math.floor(lh / S(1.7))))), bold = true, fgcolor = Blitbuffer.COLOR_WHITE }
    local sz = t:getSize()
    t:paintTo(bb, bx + math.floor((body - sz.w) / 2), wy + wh + math.floor((lh - sz.h) / 2))
    t:free()
    if charging then -- (its lead, plugged into the terminal and off the desk's edge)
        local ly = by + math.floor(bh / 2) - S(1)
        bb:paintRect(bx + bw + nub, ly, math.max(0, x + w - (bx + bw + nub)), math.max(2, S(3)), black)
    end
end

--- The flip clock's case in a place w x h: its height and its feet's (the battery beside it is as tall). Pure but for S.
function Desk.clockCase(w, h)
    local foot = math.max(S(4), math.floor(h * 0.07))
    return math.max(S(30), math.min(h - foot - S(6), math.floor((w - S(6)) * 0.56))), foot
end

--- A time as the flip clock's two cards and its half: "5:07 PM" → "5", "07", "PM"; "17:07" → "17", "07", "". Pure.
function Desk.flipCards(text)
    local hh, mm, half = tostring(text or ""):match("^(%d+):(%d+)%s*(%a*)$")
    if not hh then return tostring(text or ""), "", "" end
    return hh, mm, half or ""
end

--- The clock and the battery again, as the minute turns (Home's clock tick: Desk.build): the desk under them, then each.
function Page:paintClockBits(bb)
    local rect = self.clock_bits and self.clock_bits.dimen
    if not rect then return end
    self:fill(bb, rect.x, rect.y, rect.w, rect.h, Desk.PAL.desk)
    for _i, id in ipairs({ "clock", "battery" }) do
        local pl = self.places[id]
        if pl and self.dimen then
            pcall(function() self[Page.PAINT[id]](self, bb, self.dimen.x + pl.x, self.dimen.y + pl.y, pl.w, pl.h, {}) end)
        end
    end
end

--- The pad the sticky notes come off (All notes): a white pad bound down its left, its name, how many, ruled lines.
function Page:paintPad(bb, x, y, w, h, t)
    local P = Desk.PAL
    self:fill(bb, x + S(3), y + S(4), w, h, P.shadow)
    self:fill(bb, x, y, w, h, P.page)
    frame(bb, x, y, w, h)
    local bind = math.max(S(8), math.floor(w * 0.07))
    bb:paintRect(x, y, bind, h, Blitbuffer.COLOR_BLACK)
    local tx, tw = x + bind + S(8), w - bind - S(16)
    local ty = y + S(8)
    ty = ty + words(bb, t.label, face(17), tx, ty, tw, { bold = true })
    if t.foot then ty = ty + words(bb, t.foot, face(13), tx, ty, tw, { color = Blitbuffer.gray(0.7) }) end
    for ly = ty + S(16), y + h - S(10), S(18) do bb:paintRect(tx, ly, tw, math.max(1, S(1)), Blitbuffer.gray(0.3)) end
end

function Page:paintNote(bb, x, y, w, h, t, n)
    local pal = Desk.PAL["note" .. n] or Desk.PAL.note1
    local bg = self:ink(pal)
    self:fill(bb, x + S(3), y + S(4), w, h, Desk.PAL.shadow)
    self:fill(bb, x, y, w, h, pal)
    frame(bb, x, y, w, h)
    -- its tape
    local tw = math.min(S(54), w - S(20))
    bb:paintRect(x + math.floor((w - tw) / 2), y - S(5), tw, S(11), Blitbuffer.gray(0.28))
    para(bb, t.text, hand(21), x + S(10), y + S(13), w - S(20), h - S(22), bg)
end

function Page:paintCalendar(bb, x, y, w, h, t)
    local P = Desk.PAL
    self:sheet(bb, x, y, w, h)
    local top = S(22)
    self:fill(bb, x, y, w, top, P.cal_top)
    frame(bb, x, y, w, top)
    words(bb, t.month:upper(), face(12), x + S(4), y + S(3), w - S(8), { bold = true, centre = true, color = Blitbuffer.COLOR_WHITE })
    local lines_h = #t.lines > 0 and math.min(#t.lines, Desk.EVENTS) * S(19) + S(8) or 0
    local mid_h = h - top - lines_h
    local dh = words(bb, t.day, face(math.max(18, math.min(40, math.floor(mid_h / S(1) * 0.42))), true), x + S(4),
        y + top + math.max(0, math.floor(mid_h * 0.08)), w - S(8), { bold = true, centre = true })
    if mid_h > dh + S(22) then
        words(bb, t.weekday, face(12), x + S(4), y + top + math.floor(mid_h * 0.08) + dh, w - S(8), { centre = true, color = Blitbuffer.gray(0.7) })
    end
    if lines_h > 0 then
        local ly = y + h - lines_h
        bb:paintRect(x + S(6), ly, w - S(12), 1, Blitbuffer.COLOR_BLACK)
        for i = 1, math.min(#t.lines, Desk.EVENTS) do
            words(bb, t.lines[i], face(13), x + S(6), ly + S(4) + (i - 1) * S(19), w - S(12))
        end
    end
end

function Page:paintGames(bb, x, y, w, h, t)
    local P = Desk.PAL
    self:fill(bb, x + S(3), y + S(4), w, h, P.shadow)
    self:fill(bb, x, y, w, h, P.edge)
    frame(bb, x, y, w, h)
    local b = S(7)
    self:fill(bb, x + b, y + b, w - 2 * b, h - 2 * b, P.felt)
    frame(bb, x + b, y + b, w - 2 * b, h - 2 * b)
    -- a word in tiles across the felt
    local word = { "P", "L", "A", "Y" }
    local side = math.max(S(16), math.min(math.floor((w - 2 * b - S(22)) / #word) - S(4), math.floor((h - 2 * b) * 0.42)))
    local tx = x + math.floor((w - (#word * (side + S(4)) - S(4))) / 2)
    local ty = y + b + math.max(S(6), math.floor((h - 2 * b) * 0.16))
    for i, ch in ipairs(word) do
        local cx = tx + (i - 1) * (side + S(4))
        self:fill(bb, cx, ty, side, side, P.tile)
        frame(bb, cx, ty, side, side)
        local fsz = math.max(10, math.floor(side / S(1) * 0.5))
        words(bb, ch, face(fsz), cx, ty + math.floor(side * 0.14), side, { bold = true, centre = true })
    end
    words(bb, t.label, face(15), x + b + S(4), y + h - b - S(26), w - 2 * b - S(8), { bold = true, centre = true, color = Blitbuffer.COLOR_WHITE })
end

function Page:paintRecipes(bb, x, y, w, h, t)
    local P = Desk.PAL
    local bg = self:ink(P.card)
    self:sheet(bb, x, y, w, h, P.card)
    local pad = S(10)
    local ty = y + pad
    ty = ty + words(bb, _("RECIPES"), face(11), x + pad, ty, w - 2 * pad, { bold = true, color = Blitbuffer.gray(0.6) }) + S(2)
    ty = ty + para(bb, t.label, face(20, true), x + pad, ty, w - 2 * pad, math.floor(h * 0.4), bg, { bold = true }) + S(4)
    self:fill(bb, x + pad, ty, w - 2 * pad, math.max(1, S(1)), P.rule)
    -- an index card's faint lines, a recipe's name written on each while there are names and room
    local step, k = S(22), 0
    for ly = ty + step, y + h - pad - S(20), step do
        k = k + 1
        local name = t.names and t.names[k]
        if name then words(bb, name, face(13), x + pad, ly - S(19), w - 2 * pad) end
        bb:paintRect(x + pad, ly, w - 2 * pad, 1, Blitbuffer.gray(0.25))
    end
    if t.foot then words(bb, t.foot, face(12), x + pad, y + h - pad - S(16), w - 2 * pad, { color = Blitbuffer.gray(0.7) }) end
end

function Page:paintHouse(bb, x, y, w, h, t)
    local P = Desk.PAL
    self:sheet(bb, x, y, w, h)
    local st = t.status
    local lines = Desk.houseLines(st, os.time())
    local line_h = S(20)
    local room = h - S(16) - S(24) - #lines * line_h -- (the name above, the lines under the dial)
    -- the thermostat's dial: a ring (warm while heating, cool while cooling), the temperature inside it
    local d = math.max(S(40), math.min(w - S(30), room))
    local cx, cy = x + math.floor(w / 2), y + S(8) + S(22) + math.floor(d / 2)
    local r = math.floor(d / 2)
    local ring = st and st.action == "heating" and P.heat or st and st.action == "cooling" and P.cool or P.dial
    bb:paintCircle(cx, cy, r, Blitbuffer.COLOR_BLACK, math.max(2, S(2)))
    bb:paintCircle(cx, cy, r - S(3), (self:ink(ring)), math.max(S(4), math.floor(r * 0.12)))
    bb:paintCircle(cx, cy, r - S(3) - math.max(S(4), math.floor(r * 0.12)), Blitbuffer.COLOR_BLACK, math.max(1, S(1)))
    words(bb, t.label, face(14), x + S(8), y + S(8), w - S(16), { bold = true })
    if st and st.temp then
        local big = require("ui/widget/textwidget"):new{ text = require("gzreader_homeassistant").fmt(st.temp) .. "\u{00B0}",
            face = face(math.max(18, math.min(34, math.floor(r / S(2.2))))), bold = true }
        local sz = big:getSize()
        big:paintTo(bb, cx - math.floor(sz.w / 2), cy - math.floor(sz.h / 2) - (st.target and S(8) or 0))
        big:free()
        local under = st.off and _("Off") or st.target and ("\u{2192} " .. require("gzreader_homeassistant").fmt(st.target) .. "\u{00B0}") or nil
        if under then words(bb, under, face(13), cx - r, cy + math.floor(sz.h / 2) - S(8), 2 * r, { centre = true }) end
    else
        bb:paintRect(cx - S(1), cy - r + S(10), S(3), math.floor(r * 0.45), Blitbuffer.COLOR_BLACK)
    end
    local ly = cy + r + S(6)
    for i, line in ipairs(lines) do
        if ly + line_h > y + h - S(4) then break end
        words(bb, line, face(13), x + S(8), ly, w - S(16), { centre = true, bold = i == 1 and st and #st.open > 0 or nil })
        ly = ly + line_h
    end
end

--- The house again (its refresher: a new answer from Home Assistant): the desk under it, then it.
function Page:paintHouseBits(bb)
    local rect = self.house_bits and self.house_bits.dimen
    local pl = self.places.house
    if not (rect and pl and self.dimen) then return end
    self:fill(bb, rect.x, rect.y, rect.w, rect.h, Desk.PAL.desk)
    for _i, t in ipairs(self.things) do
        if t.id == "house" then pcall(self.paintHouse, self, bb, self.dimen.x + pl.x, self.dimen.y + pl.y, pl.w, pl.h, t) end
    end
end

function Page:paintShelf(bb, x, y, w, h, t)
    local P = Desk.PAL
    local plank = math.max(S(8), math.floor(h * 0.14))
    local base = y + h - plank
    -- the button at the right, the spines along the rest
    local bw = math.min(math.floor(w * 0.34), S(170))
    local bx = x + w - bw
    local bh = math.min(h - plank - S(10), S(52))
    local by = base - bh - S(6)
    local sx = x + S(8)
    local books = t.books or {}
    t.hits = {}
    local k = 0
    while sx < bx - S(40) do
        k = k + 1
        local book = books[k]
        if #books > 0 and not book then break end -- (only the books read: no blank ones beside them)
        local pal = P.spines[(k - 1) % #P.spines + 1]
        local sw = book and S(34 + (k * 7) % 10) or S(18 + (k * 7) % 12)
        local sh = math.floor((h - plank) * (0.72 + ((k * 5) % 7) * 0.04))
        if sx + sw > bx - S(16) then break end
        self:fill(bb, sx, base - sh, sw, sh, pal)
        frame(bb, sx, base - sh, sw, sh)
        if book then
            Page.spineTitle(bb, book.title, sx, base - sh, sw, sh, pal[2] >= 0.5)
            t.hits[#t.hits + 1] = { x = sx, y = base - sh, w = sw, h = sh, path = book.path }
        end
        sx = sx + sw + S(2)
    end
    self:fill(bb, x, base, w, plank, P.edge)
    frame(bb, x, base, w, plank)
    if t.label then
        bb:paintRect(bx, by, bw, bh, Blitbuffer.COLOR_WHITE)
        frame(bb, bx, by, bw, bh, math.max(2, S(2)))
        words(bb, t.label, face(15), bx + S(4), by + math.floor((bh - S(20)) / 2), bw - S(8), { bold = true, centre = true })
    end
end

--- A book's title down its spine (read with your head to the right, as on a shelf): white on a dark spine.
function Page.spineTitle(bb, title, x, y, w, h, light)
    local TextWidget = require("ui/widget/textwidget")
    local long = h - S(12)
    if long < S(20) or w < S(14) then return end
    -- (drawn black on white, turned, then its dark pixels painted in the spine's ink)
    local tw = TextWidget:new{ text = title, face = face(w >= S(38) and 14 or 12), bold = true, max_width = long }
    local sz = tw:getSize()
    local flat = Blitbuffer.new(sz.w, sz.h, Blitbuffer.TYPE_BB8)
    flat:fill(Blitbuffer.COLOR_WHITE)
    tw:paintTo(flat, 0, 0)
    tw:free()
    local up = flat:rotatedCopy(270)
    flat:free()
    -- (the letters only: the white round them left out, so the spine's colour shows)
    local ux, uy = x + math.floor((w - up:getWidth()) / 2), y + S(6)
    local ink = light and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK
    for py = 0, up:getHeight() - 1 do
        for px = 0, up:getWidth() - 1 do
            local v = up:getPixel(px, py):getColor8().a
            if v < 0x80 then bb:setPixel(ux + px, uy + py, ink) end
        end
    end
    up:free()
end

--- The Catalog: a card catalogue's drawers (a label holder and a pull on each), its name on a plate.
function Page:paintCatalog(bb, x, y, w, h, t)
    local P = Desk.PAL
    self:fill(bb, x + S(3), y + S(4), w, h, P.shadow)
    self:fill(bb, x, y, w, h, P.edge)
    frame(bb, x, y, w, h, math.max(2, S(2)))
    local plate_h = math.min(S(34), math.floor(h * 0.36))
    local cols, rows = w >= S(150) and 3 or 2, (h - plate_h) >= S(70) and 2 or 1
    local gap = S(5)
    local dw = math.floor((w - (cols + 1) * gap) / cols)
    local dh = math.floor((h - plate_h - (rows + 1) * gap) / rows)
    for r = 0, rows - 1 do
        for c = 0, cols - 1 do
            local dx, dy = x + gap + c * (dw + gap), y + gap + r * (dh + gap)
            self:fill(bb, dx, dy, dw, dh, P.desk)
            frame(bb, dx, dy, dw, dh)
            -- (its label holder, and the pull under it)
            local lw, lh = math.floor(dw * 0.5), math.max(S(6), math.floor(dh * 0.3))
            local lx, ly = dx + math.floor((dw - lw) / 2), dy + math.floor(dh * 0.18)
            bb:paintRect(lx, ly, lw, lh, Blitbuffer.COLOR_WHITE)
            frame(bb, lx, ly, lw, lh)
            local pw = math.max(S(8), math.floor(dw * 0.2))
            bb:paintRect(dx + math.floor((dw - pw) / 2), ly + lh + S(4), pw, math.max(2, S(3)), Blitbuffer.COLOR_BLACK)
        end
    end
    local py = y + h - plate_h
    bb:paintRect(x + gap, py, w - 2 * gap, plate_h - gap, Blitbuffer.COLOR_WHITE)
    frame(bb, x + gap, py, w - 2 * gap, plate_h - gap, math.max(2, S(2)))
    words(bb, t.label, face(15), x + gap + S(2), py + math.floor((plate_h - gap - S(20)) / 2), w - 2 * gap - S(4), { bold = true, centre = true })
end

Page.PAINT = {
    book = "paintBook", paper = "paintPaper", quick = "paintTrayButton", draw = "paintTrayButton", journal = "paintTrayButton",
    calendar = "paintCalendar", games = "paintGames", recipes = "paintRecipes", house = "paintHouse", shelf = "paintShelf",
    catalog = "paintCatalog", allnotes = "paintPad", clock = "paintClock", battery = "paintBattery",
}

local function key_hints()
    local gs = rawget(_G, "G_reader_settings")
    return Device:hasKeyboard() and not Device:isTouchDevice() and gs and gs:nilOrTrue("gzreader_tab_key_hints")
end

function Page:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    -- (Home stays under the other tabs: when it's seen again and the day's files have
    -- changed since it was drawn, Home is asked to draw it again)
    local now = os.time()
    if not self.asked and now - (self.checked or now) >= Desk.CHECK then
        self.checked = now
        if Desk.signature() ~= self.sig then
            self.asked = true
            Log.info("home desk: the day's files changed; drawn again")
            require("ui/uimanager"):nextTick(function()
                local ok, res = pcall(function() local Home = home_api(); return Home and Home.rebuildActive() end)
                if not ok or res ~= true then Log.warn("home desk: not drawn again:", tostring(res)) end
            end)
        end
    end
    local P = Desk.PAL
    -- the desk: its wood, a few lines of grain, a dark edge
    self:fill(bb, x, y, self.w, self.h, P.desk)
    for gy = S(26), self.h - S(10), S(46) do self:fill(bb, x + S(6), y + gy, self.w - S(12), math.max(1, S(1)), P.grain) end
    frame(bb, x, y, self.w, self.h, math.max(2, S(2)))
    if self.house_bits then
        local hp = self.places.house
        self.house_bits.dimen = hp and Geom:new{ x = x + hp.x, y = y + hp.y, w = hp.w + S(4), h = hp.h + S(5) } or nil
    end
    if self.clock_bits then
        -- (where the clock and the battery are, for the minute's repaint of only them)
        local a, b = self.places.clock, self.places.battery
        local first, last = a or b, b or a
        self.clock_bits.dimen = first and Geom:new{ x = x + first.x, y = y + first.y, w = last.x + last.w - first.x, h = first.h } or nil
    end
    for _i, t in ipairs(self.things) do
        local pl = self.places[t.id]
        if pl then
            local n = t.id:match("^note(%d)$")
            local ok, err = pcall(function()
                if n then self:paintNote(bb, x + pl.x, y + pl.y, pl.w, pl.h, t, tonumber(n))
                else self[Page.PAINT[t.id]](self, bb, x + pl.x, y + pl.y, pl.w, pl.h, t) end
            end)
            if not ok and not self.warned then
                self.warned = true
                Log.warn("home desk: drawing", t.id, tostring(err))
            end
            local tg = t.target
            if tg then
                local m = S(5)
                tg._focus_rect = { x = x + pl.x - m, y = y + pl.y - m, w = pl.w + 2 * m, h = pl.h + 2 * m }
                if self.menu and self.menu._zen_home_focus_id == tg.id then
                    frame(bb, tg._focus_rect.x, tg._focus_rect.y, tg._focus_rect.w, tg._focus_rect.h, math.max(3, S(3)))
                end
                if tg.shortcut and key_hints() then
                    pcall(function()
                        local side = S(22)
                        local icon = require("ui/widget/menu").getItemShortCutIcon(nil, Geom:new{ w = side, h = side }, tg.shortcut, "square")
                        bb:paintRect(x + pl.x + S(3), y + pl.y + S(3), side, side, Blitbuffer.COLOR_WHITE)
                        icon:paintTo(bb, x + pl.x + S(3), y + pl.y + S(3))
                        if icon.free then icon:free() end
                    end)
                end
            end
        end
    end
end

--- A tap: what's under it opens.
function Page:onTapDesk(_arg, ges)
    local pos = ges and ges.pos
    if not (pos and self.dimen and self.dimen:contains(pos)) then return false end
    for _i, t in ipairs(self.things) do
        local pl = self.places[t.id]
        if pl and pos.x >= self.dimen.x + pl.x and pos.x < self.dimen.x + pl.x + pl.w
                and pos.y >= self.dimen.y + pl.y and pos.y < self.dimen.y + pl.y + pl.h then
            for _j, hit in ipairs(t.hits or {}) do
                if pos.x >= hit.x and pos.x < hit.x + hit.w and pos.y >= hit.y and pos.y < hit.y + hit.h then
                    Log.info("home desk: opened a book from the shelf")
                    if self.open_book then pcall(self.open_book, hit.path) end
                    return true
                end
            end
            Log.info("home desk: opened", t.id)
            local ok, err = pcall(t.open)
            if not ok then Log.warn("home desk: opening", t.id, tostring(err)) end
            return true
        end
    end
    -- (the bare desk at the top of the screen: the menu, as everywhere)
    if self.open_top_menu and self.open_top_menu(ges) then return true end
    return true
end

Desk.Page = Page

--- Home's row: the desk, ctx.width x ctx.height (ZenOS's home_page.lua calls it).
function Desk.build(ctx)
    local plugin = plugin_of()
    local all = Desk.things(plugin, ctx)
    local things = Desk.shown(all) -- (less what was taken off it: a hold on the desk)
    local ids = {}
    for i, t in ipairs(things) do ids[i] = t.id end
    local page = Page:new{ w = ctx.width, h = ctx.height, things = things, menu = ctx.menu,
        places = Desk.layout(ids, ctx.width, ctx.height, S(1)),
        colour = require("gzreader_colour").enabled(), open_top_menu = ctx.openTopMenu }
    page.dimen = Geom:new{ w = ctx.width, h = ctx.height }
    page.sig, page.checked = Desk.signature(), os.time()
    -- the clock and the battery are drawn again as the minute turns and as the battery's state changes
    -- (Home has no status bar while it's a desk, and ticks what's registered here)
    if type(ctx.registerClockRefresh) == "function" and (page.places.clock or page.places.battery) then
        page.clock_bits = { paintTo = function(_self, bb) page:paintClockBits(bb) end }
        ctx.registerClockRefresh(function() return true end, page.clock_bits, { "time", "battery" })
    end
    -- the house kept current: asked again on the minute's tick (every HOUSE_EVERY s, Wi-Fi on), drawn again when it changed
    local house_t
    for _i, t in ipairs(page.things) do if t.id == "house" then house_t = t end end
    if house_t and type(ctx.registerClockRefresh) == "function" then
        page.house_bits = { paintTo = function(_self, bb) page:paintHouseBits(bb) end }
        local shown = Desk.houseSig(house_t.status)
        ctx.registerClockRefresh(function(keys)
            if type(keys) == "table" then
                for _i, k in ipairs(keys) do if k == "time" then Desk.houseTick(plugin, os.time()) end end
            end
            local okc, cached = pcall(function() return require("gzreader_homeassistant").loadCache() end)
            local st = okc and Desk.houseStatus(cached) or nil
            local sig = Desk.houseSig(st)
            if not st or sig == shown then return false end
            shown, house_t.status = sig, st
            return true
        end, page.house_bits, { "time", "gz_house" })
        -- (kept a while ago: asked for at once)
        require("ui/uimanager"):nextTick(function() Desk.houseTick(plugin, os.time()) end)
    end
    page.open_book = ctx.openBook
    if Device:isTouchDevice() then
        page.ges_events = { TapDesk = { GestureRange:new{ ges = "tap", range = function() return page.dimen end } },
            HoldDesk = { GestureRange:new{ ges = "hold", range = function() return page.dimen end } } }
        -- a hold anywhere on the desk: what's on it (not Home's widget list: the desk is one row of Home's)
        function page:onHoldDesk(_arg, ges)
            if not (ges and ges.pos and self.dimen and self.dimen:contains(ges.pos)) then return false end
            Desk.editMenu(all)
            return true
        end
    end
    -- the 5-way's stops and the letters: one for each thing (Home's own machinery)
    if type(ctx.registerHomeFocusTarget) == "function" then
        for _i, t in ipairs(things) do
            local pl = page.places[t.id]
            if pl then
                t.target = { key = "gz:desk:" .. t.id, subrow = pl.row, col = pl.col, width = pl.w, height = pl.h,
                    own_focus_box = true, activate = function()
                        Log.info("home desk: opened", t.id)
                        local ok, err = pcall(t.open)
                        if not ok then Log.warn("home desk: opening", t.id, tostring(err)) end
                        return true
                    end }
                ctx.registerHomeFocusTarget(t.target, { getSize = function() return Geom:new{ w = 1, h = 1 } end })
            end
        end
    end
    Log.info("home desk: built with", #things, "things,", ctx.width, "x", ctx.height)
    return page
end

return Desk
