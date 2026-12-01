-- The feature video's tour, on a Kindle Scribe Colorsoft (GZ_EMU_MODEL=scribecs):
-- Home, the daily paper, the game board, the bookshelf's theme, the Catalog
-- (browsing, a book, requests), audiobooks and music, the calendar, the
-- house (and scents), recipes, notes (typing, drawing with the pen's tools,
-- pressure and tilt, the journal, the papers and planners) and the device
-- hub. Each chapter and caption goes to the video's events (make_video.py
-- draws them). Run by feature_video.sh, which starts the demo servers:
--   demo/demo_bookorbit.py 18196, demo/demo_plex.py 18090, demo/mock_memos.py 18091,
--   demo/mock_homeassistant.py 18095, demo/mock_mealie.py 18097,
--   demo/demo_caldav.py 18098, hub/gzhub 18377 (GZ_HUB, GZ_HUB_CODE_ME, GZ_HUB_CODE_MAYA).
-- GZ_DEMO_ONLY=paper,games: only those chapters (after the set-up).
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local LIB = os.getenv("GZ_SHOTS_LIB")
local HUB, CODE_ME, CODE_MAYA = os.getenv("GZ_HUB"), os.getenv("GZ_HUB_CODE_ME"), os.getenv("GZ_HUB_CODE_MAYA")
local ONLY = {}
for w in (os.getenv("GZ_DEMO_ONLY") or ""):gmatch("[^,]+") do ONLY[w] = true end
local function UIM() return require("ui/uimanager") end
local function fm() return require("apps/filemanager/filemanager").instance end
local function plugin() return fm() and fm().gzreader end
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local function home_dir() return G_reader_settings:readSetting("home_dir") or "/mnt/us/GZreader" end
local function closeAbove()
    local st = UIM()._window_stack
    for i = #st, 1, -1 do
        local w = st[i].widget
        if w.name ~= "home" and w ~= fm() then pcall(function() UIM():close(w) end) end
    end
end
local function centre(d) return { d.x + math.floor(d.w / 2), d.y + math.floor(d.h / 2) } end
local W, H
local function pt(fx, fy) return { math.floor(W * fx), math.floor(H * fy) } end
-- a tab on the tab bar along the foot, by its place (Home, Downloads, Catalog, Notes, Calendar, House…)
local TABS = { "Home", "Downloads", "Catalog", "Notes", "Calendar", "House" }
local function tabAt(name)
    local n, k = #TABS, 1
    for i, t in ipairs(TABS) do if t == name then k = i end end
    return { math.floor(W * (k - 0.5) / n), H - 60 }
end

-- the video's words: a chapter's title card, a caption under the screen, a pause on the screen
local chapter_list = {}
local function chapter(id, title, sub, steps)
    chapter_list[#chapter_list + 1] = { id = id, title = title, sub = sub, steps = steps }
end
local function caption(text) add({ fn = function(E) E.videoEvent("caption", text) end }) end
local function hold(sec) add({ fn = function(E) E.videoEvent("hold", sec) end }) end
local function step(fn, after) add({ fn = fn, after = after or 3 }) end

---------------------------------------------------------------- set-up
add({ fn = function(E)
    W, H = require("device").screen:getWidth(), require("device").screen:getHeight()
    G_reader_settings:saveSetting("color_rendering", true)
    closeAbove()
    local p = plugin()
    -- books: BookOrbit (sign-in and its API key)
    local KEY = "bok_" .. string.rep("a1B2c3D4e5", 4) .. "f6G7h8I9j"
    local ok, err = p:connect("http://127.0.0.1:18196", "will-kindle", "hunter22", "bookorbit")
    E.say("bookorbit:", tostring(ok), tostring(err), "key:", tostring(p:setBookOrbitApiKey(KEY)))
    -- music: Plex
    local Plex = require("gzreader_plex")
    Plex.TV = "http://127.0.0.1:18090"
    p.store.plex = p.store.plex or {}
    p.store.plex.token, p.store.plex.username = "plex-token", "Reader"
    pcall(function() return Plex:new(p.store.plex):connect("plex-token", "srv1") end)
    -- notes: Memos
    p.store.memos = { server = "http://127.0.0.1:18091", token = "memos-test-token", prefix = "/api/v1", user = "Will", queue = {} }
    if p.saveStore then p:saveStore() end
    -- house, recipes, calendar
    E.say("house:", tostring(require("gzreader_homeassistant").connect(p, "127.0.0.1:18095", "ha-test-token")))
    E.say("recipes:", tostring(require("gzreader_mealie").connect(p, "127.0.0.1:18097", "mealie-test-token")))
    E.say("calendar:", tostring(require("gzreader_calendar").connect(p, "127.0.0.1:18098", "reader", "demo-app-password")))
    pcall(function()
        local Cal = require("gzreader_calendar")
        if Cal.connect_menu then UIM():close(Cal.connect_menu); Cal.connect_menu = nil end
    end)
    pcall(function() require("gzreader_house").setTabShown(true) end)
    -- the hub: this Kindle joined (Will's), and Maya's Kindle joined too, as a friend to play with
    if HUB and CODE_ME then
        local hok, herr = require("gzreader_hub").connect(p, HUB, CODE_ME)
        E.say("hub:", tostring(hok), tostring(herr))
        if CODE_MAYA then
            local _, data = require("gzreader_hubgames").raw(HUB, "none", "POST", "/api/v1/enrol", { code = CODE_MAYA, name = "Maya's Kindle" })
            _G.GZ_MAYA_TOKEN = type(data) == "table" and data.token or nil
        end
    end
    -- the paper and the game board on Home's shelf; today's paper made from sample feeds
    pcall(function()
        require("gzreader_gameboard").applySetup(p, { gz_paper = true, gz_games = true })
        local Daily = require("gzreader_daily")
        Daily.fetch = function() return nil, "offline" end
        local PICS = os.getenv("GZ_DEMO_PICTURES")
        local function item(t, hours)
            local pic = t[3] and ('<enclosure url="https://pictures.example.com/' .. t[3] .. '.jpg" type="image/jpeg"/>') or ""
            return "<item><title>" .. t[1] .. "</title><link>https://news.example.com/" .. t[1]:gsub("%W", "-")
                .. "</link>" .. pic .. "<description><![CDATA[<p>" .. t[2] .. "</p>]]></description><pubDate>"
                .. os.date("!%a, %d %b %Y %H:%M:%S GMT", os.time() - hours * 3600) .. "</pubDate></item>"
        end
        local FEEDS = {
            world = { "Example World", "World", {
                { "Seven tall ships sail into the harbour for the winter fair", "Crowds lined the sea wall at dawn as the ships came in one by one, flags up, to be open to visitors all week.", "ship" },
                { "Council votes to keep the old bridge open through the winter", "After a long evening the vote was nine to two: the stone bridge stays open to walkers and bicycles until spring." },
                { "Harvest festival moved indoors as rain sets in", "The market hall was full by ten, with pumpkins stacked to the rafters and a brass band in the gallery.", "pumpkin" },
                { "A night train returns to the mountain line", "Sleeper carriages run again from next month, three nights a week, arriving at the lakes in time for breakfast." } } },
            science = { "Example Science", "Science", {
                { "A comet returns after four hundred years", "It should be visible to the naked eye for a fortnight, low in the west just after sunset; binoculars help.", "binocular" },
                { "Why moss grows faster on old slate roofs", "Researchers found that the slate holds just enough water through dry spells, and the moss does the rest.", "plant4" },
                { "Bees remember the way home by the sun", "Tagged bees found their hive from three kilometres away, steering by the sun's place in the sky.", "plant1" },
                { "The oldest clock in the city keeps time again", "Volunteers spent two winters rebuilding its gears by hand; it chimed the hour for the first time on Sunday.", "clock" } } },
            books = { "Example Books", "Books", {
                { "Persuasion, two hundred years on", "A new reading group meets on Thursdays to read Austen's last novel a chapter a week, with tea.", "cover4" },
                { "A library on a boat calls at twelve islands", "The floating library carries four thousand books and lends them for a month at a time, until it calls again.", "lantern" },
                { "Notes found in the margins of a borrowed atlas", "A librarian traced the pencilled notes to a sailor who borrowed the atlas in 1911 and never brought it back.", "cover6" },
                { "Why we still read Moby Dick", "Three readers explain what keeps bringing them back to the whale, and which chapters they skip.", "cover2" } } },
            good = { "Example Good News", "Good news", {
                { "A town plants a tree for every child born this year", "Two hundred and twelve saplings went into the park this weekend, each with a small wooden label.", "plant2" },
                { "Volunteers repair a hundred bicycles in a weekend", "The repaired bicycles go to the school's new cycling club, with a helmet and a lock each." },
                { "A cat finds its way home after six weeks away", "Its family had nearly given up; the cat was waiting on the doorstep, thinner and very pleased with itself.", "cat" } } },
            food = { "Example Kitchen", "Food", {
                { "The best soups for a cold week", "A cook's five favourites, from leek and potato to a spiced squash soup that takes twenty minutes.", "jug" },
                { "Bread, slowly: an overnight loaf", "Mix it before bed, shape it in the morning, and it's out of the oven by lunch." } } },
        }
        local bodies, feeds = {}, {}
        for id, f in pairs(FEEDS) do
            local parts = { "<rss><channel><title>" .. f[1] .. "</title>" }
            for i, t in ipairs(f[3]) do parts[#parts + 1] = item(t, i * 2) end
            bodies[id] = table.concat(parts) .. "</channel></rss>"
            feeds[#feeds + 1] = { url = id, name = f[1], topic = f[2] }
        end
        table.sort(feeds, function(a, b) return a.url > b.url end)
        local edition = Daily.build(feeds, os.time(), function(url) return bodies[url] end)
        if edition and PICS then
            local dir = Daily.pictureDir()
            os.execute("mkdir -p '" .. dir .. "'")
            local got = Daily.addPictures(edition, dir, function(url)
                local name = url:match("/([%w%-]+)%.jpg$")
                local f = name and io.open(PICS .. "/" .. name .. ".jpg", "rb")
                if not f then return nil end
                local data = f:read("*a"); f:close(); return data
            end)
            E.say("paper pictures:", got)
        end
        if edition then Daily.keep(edition); Daily.tried_at = os.time() end
    end)
    -- a few days of puzzles already played (the trophy cabinet and the score card aren't empty)
    pcall(function()
        local B = require("gzreader_gameboard")
        local kinds = { "cross", "words", "scramble", "maze", "cross", "bingo", "words", "mancala", "scramble", "cross", "mosaic", "words" }
        local now = os.time()
        for i, k in ipairs(kinds) do
            local t = now - math.floor((#kinds - i) * 0.7) * 86400 - 3600
            local day = os.date("%Y-%m-%d", t)
            pcall(B.record, p, { kind = k, began = t - 600, set = { title = "The Daily Paper", src = { kind = "paper", id = day } } }, t)
        end
        pcall(B.note, p, { invites_sent = 1 })
        E.say("games: trophies", #(function() local n = {}; for id in pairs(B.store(p).unlocked or {}) do n[#n + 1] = id end; return n end)())
    end)
    -- books on this Kindle, read lately
    if LIB then
        for _i, id in ipairs({ 4, 1, 6, 2, 9, 3, 5, 7 }) do
            os.execute(string.format("cp '%s/%d.epub' '%s/' 2>/dev/null", LIB, id, home_dir()))
        end
        for k, id in ipairs({ 7, 5, 3, 9, 2, 6, 1, 4 }) do
            pcall(function() require("readhistory"):addItem(home_dir() .. "/" .. id .. ".epub", os.time() - 86400 * (9 - k)) end)
        end
    end
    require("common/gz_view").set("bookshelf")
    -- (a Scribe plays through Bluetooth: the emulator lacks its audio files, so say it can)
    require("gzreader_touch").btAudio = function() return true end
end, after = 20 })
add({ fn = function()
    closeAbove()
    local Home = require("common/shared_state").get(fm() and fm().zenos, "home")
    if Home then Home.invalidateLibraryCache(); Home.rebuildActive() end
end, after = 14 })
-- (the recording starts here: what came before was setting up)
add({ fn = function(E) E.videoEvent("start") end })

---------------------------------------------------------------- the chapters
chapter("home", "Home", "Your books, the daily paper and the game board on one shelf", function()
    caption("Home: the book you're reading, books read lately on the shelf, and the daily paper and game board beside them")
    step(function() local Home = require("common/shared_state").get(fm().zenos, "home"); if Home then Home.rebuildActive() end end, 8)
    hold(6)
    caption("Everything else is a tab away: Downloads, the Catalog, Notes, Calendar, House and Recipes")
    hold(4)
end)

chapter("paper", "The Daily Paper", "Your feeds, laid out as a newspaper every morning", function()
    caption("Every morning GZreader fetches your feeds and lays them out as a newspaper, with the weather and today's calendar")
    step(function() require("gzreader_dailyscreen").show(plugin()) end, 10)
    hold(5)
    caption("Turn the page for more stories")
    step(function() local pg = require("gzreader_dailyscreen").instance; if pg then pg:turn(1) end end, 8)
    hold(3)
    caption("Tap a story to read all of it; with an AI key, each one is summed up for you")
    step(function()
        local pg = require("gzreader_dailyscreen").instance
        if pg then pg:turn(-99); pg.page, pg.starts = 1, { 1 }; pg:build(); pg:open(1) end
    end, 8)
    hold(4)
    step(function() closeAbove() end, 4)
end)

chapter("games", "Game Board", "Puzzles from your own books, and games with friends", function()
    caption("The game board: crosswords, word searches and scrambles made from the words of the books you read")
    step(function(E) E.board = require("gzreader_gameboardscreen").show(plugin()) end, 8)
    hold(5)
    caption("Word Tiles: lay letter tiles on the board, against the computer or with friends on your hub")
    step(function(E)
        local card
        for _i, c in ipairs(E.board.cards) do if c.kind == "wordtiles" then card = c end end
        if card then card.run() end
    end, 5)
    step(function(E)
        local st = UIM()._window_stack
        for _r, row in ipairs(st[#st].widget.buttons or {}) do
            for _c, bt in ipairs(row) do if bt.text == "New game vs computer" then bt.callback() end end
        end
        local WT = require("gzreader_wordtiles")
        local _, g = WT.state(plugin())
        local h = require("gzreader_wordtilesscreen").instance
        if g and h then g.racks[1], g.turn = "WORDSEA", 1; h.tray, h.rack_seen = {}, nil; h:sync(); h:redraw(true) end
    end, 6)
    hold(2)
    -- W O R D S laid tile by tile, as taps on the rack and the board
    for k, l in ipairs({ "W", "O", "R", "D", "S" }) do
        step(function(E)
            local h = require("gzreader_wordtilesscreen").instance
            if not h then return end
            local used = h:usedTray()
            local idx
            for i, have in ipairs(h.tray) do if have == l and not used[i] then idx = i; break end end
            if not idx then return end
            local t = h.L.rack[idx]
            E.tap({ h.dimen.x + t.x + math.floor(t.w / 2), h.dimen.y + t.y + math.floor(t.h / 2) })
        end, 2)
        step(function(E)
            local h = require("gzreader_wordtilesscreen").instance
            if not h then return end
            local B = h.L.board
            E.tap({ h.dimen.x + B.x + (5 + k - 1) * h.L.cell + math.floor(h.L.cell / 2), h.dimen.y + B.y + 7 * h.L.cell + math.floor(h.L.cell / 2) })
        end, 2)
    end
    caption("It shows what a word would score before you play it")
    hold(3)
    step(function() local h = require("gzreader_wordtilesscreen").instance; if h then h:play() end end, 12)
    caption("The computer answers with its own word")
    hold(4)
    step(function() closeAbove() end, 4)
    caption("Trophies for what you've done, in a cabinet with a shelf for games with friends")
    step(function() require("gzreader_trophyscreen").show(plugin()) end, 8)
    hold(4)
    step(function() closeAbove() end, 4)
end)

chapter("shelf", "Bookshelf", "Your books as spines on a wooden shelf", function()
    caption("Downloads shows your books as spines on a shelf: audiobooks stand as a cassette walkman, music as a CD player")
    step(function(E) E.tap(tabAt("Downloads")) end, 12)
    hold(4)
    caption("The bookshelf's theme: the wood, and ornaments on the shelves' free ends")
    step(function() require("gzreader_shelftheme").openSettings() end, 10)
    hold(5)
    step(function() closeAbove() end, 4)
end)

chapter("catalog", "Catalog", "Browse your book server, download, or ask for a book", function()
    caption("The Catalog: everything on your book server (BookOrbit or Grimmory), on the same shelves")
    step(function() plugin():onShowGrimmoryLibrary() end, 16)
    hold(4)
    caption("A book's page: its cover, what it's about, and a tap to download it")
    step(function(E) E.tap({ math.floor(W * 0.10), math.floor(H * 0.52) }) end, 12)
    hold(4)
    step(function()
        local t = top()
        local b = require("gzreader_browser").current
        if t and t.name ~= "home" and t ~= fm() and not (b and t == b.menu) then UIM():close(t) end
    end, 5)
    caption("Genres, authors, series and collections are a tap away")
    step(function() local b = require("gzreader_browser").current; if b then pcall(function() b:openSection("books") end) end end, 6)
    caption("Requests: the order desk. Ask for a book your server doesn't have, and see how each request is getting on")
    step(function() local b = require("gzreader_browser").current; if b then b:openSection("requests") end end, 10)
    hold(5)
    caption("Request a book: type its title, and your server looks for it")
    step(function() local t = top(); if t and t.item_table and t.item_table[1] and t.item_table[1].callback then t.item_table[1].callback() end end, 6)
    hold(4)
    step(function() closeAbove() end, 5)
end)

chapter("audio", "Audiobooks and Music", "Listen on the Scribe, with Bluetooth headphones", function()
    caption("Audiobooks: each one a cassette, from your book server or Plex")
    step(function()
        plugin():onShowGrimmoryLibrary()
    end, 14)
    step(function() local b = require("gzreader_browser").current; if b then pcall(function() b:openSection("audiobooks") end) end end, 10)
    hold(5)
    step(function() closeAbove() end, 4)
    caption("Music from your Plex server: albums as CDs, playlists and what you played lately")
    step(function() require("gzreader_musictab").show(plugin()) end, 12)
    hold(5)
    step(function() closeAbove() end, 4)
end)

chapter("calendar", "Calendar", "Your calendars from CalDAV or calendar links", function()
    caption("The Calendar tab: your CalDAV calendars and calendar links, as an agenda")
    step(function() local Cal = require("gzreader_calendar"); Cal.cached_at = nil; Cal.show(plugin()) end, 18)
    hold(4)
    caption("A week at a glance")
    step(function() require("gzreader_calendar").setLayout(plugin(), "week") end, 8)
    hold(3)
    caption("And the whole month")
    step(function() require("gzreader_calendar").setLayout(plugin(), "month") end, 8)
    hold(3)
    step(function() require("gzreader_calendar").setLayout(plugin(), "agenda"); closeAbove() end, 4)
end)

chapter("house", "House", "Your Home Assistant, room by room", function()
    caption("The House tab: your Home Assistant's rooms, lights, heating and more")
    step(function() require("gzreader_house").show(plugin()) end, 14)
    hold(4)
    caption("A tap on a light: its dimmer")
    step(function() pcall(function() require("gzreader_house").instance:tap("light.living_room_ceiling") end) end, 6)
    hold(3)
    step(function() local t = top(); if t and t.name ~= "gz_house" and t.name ~= "home" and t ~= fm() then UIM():close(t) end end, 3)
    caption("Scents: today's fragrance for each room, what to wear, and your stock of pods and candles")
    step(function() pcall(function() require("gzreader_scentview").show(require("gzreader_house").instance) end) end, 12)
    hold(4)
    step(function() pcall(function() require("gzreader_scentview").instance:go("wear") end) end, 8)
    hold(3)
    step(function() closeAbove() end, 4)
end)

chapter("recipes", "Recipes", "Your Mealie recipes as a recipe box", function()
    caption("Recipes from Mealie, as cards in a recipe box with a divider for each category")
    step(function() require("gzreader_recipes").show(plugin()) end, 12)
    hold(4)
    caption("Open a card to cook from it")
    step(function()
        local t = top()
        local it = t and t.item_table
        for _i, row in ipairs(it or {}) do if row.recipe or row.gz_recipe then pcall(row.callback); break end end
    end, 8)
    hold(4)
    caption("New recipe: draw it on a recipe card or import a note, and Mealie's AI writes it up")
    step(function()
        -- (the card put away, back to the box, and its New recipe choices)
        local t = top()
        if t and t ~= require("gzreader_recipes").instance then UIM():close(t) end
        local box = require("gzreader_recipes").instance
        if box then pcall(function() box:newRecipe() end) end
    end, 8)
    hold(4)
    step(function() closeAbove() end, 4)
end)

chapter("notes", "Notes", "Your Memos notes, typed or written by hand", function()
    caption("Notes from your Memos server, as sticky notes on a board")
    step(function() require("gzreader_notes").show(plugin()) end, 14)
    hold(4)
    caption("Typing a note: the keyboard has / for Memos' blocks and # for tags")
    step(function(E)
        E.ed = require("gzreader_noteeditor").show({ memo = { content = "", visibility = "PRIVATE" }, on_save = function() end })
    end, 6)
    step(function(E) local r = E.ed and E.ed.rich_input; if r and r.onShowKeyboard then r:onShowKeyboard() end end, 4)
    for _i, chunk in ipairs({ "Weekend ", "market: ", "plums, ", "bread, ", "flowers" }) do
        step(function(E) local r = E.ed and E.ed.rich_input; if r then r:addChars(chunk) end end, 1.5)
    end
    step(function(E)
        local r = E.ed and E.ed.rich_input
        if not r then return end
        r:addChars("\n")
        -- (the keyboard's own / key: the blocks list opens under the line)
        local kb = r.keyboard
        for _r, row in ipairs(kb and kb.layout or {}) do
            for _c, k in ipairs(row) do if k.label == "/" and k.callback then k.callback(); return end end
        end
    end, 4)
    caption("/ on a new line lists Memos' blocks: headings, lists, checklists, quotes")
    hold(4)
    step(function() closeAbove() end, 4)
end)

-- the drawing: the pen's tools, colours, pressure and tilt
local function drawScreen() return find("gz_drawscreen") end
local function toolAt(id)
    local d = drawScreen()
    for _i, b in ipairs(d and d.buttons or {}) do
        if b.tool.id == id then return { b.rect.x + (d.ox or 0) + math.floor(b.rect.w / 2), b.rect.y + (d.oy or 0) + math.floor(b.rect.h / 2) } end
    end
end
-- (a tool chosen through the screen's own tap handler: on the emulated Colorsoft, pen taps
-- don't reach the toolbar and finger taps straight after a stroke are taken for a palm;
-- the tap is still logged so the edit draws its ring)
local function penTool(E, id)
    local d, p = drawScreen(), toolAt(id)
    if not (d and p) then return false end
    E.videoEvent("tap", p[1], p[2])
    d:tapAt(p[1] - (d.ox or 0), p[2] - (d.oy or 0))
    return true
end
-- a wave across the page at fy, from fx0 to fx1: pressure and tilt from functions of 0..1
local function wave(fy, fx0, fx1, press, tilt)
    local pts = {}
    for i = 0, 24 do
        local f = i / 24
        local p = pt(fx0 + (fx1 - fx0) * f, fy + 0.012 * math.sin(f * 6.28 * 1.5))
        p[3] = press and press(f) or 1500
        if tilt then p[4], p[5] = tilt(f), 0 end
        pts[#pts + 1] = p
    end
    return pts
end

chapter("drawing", "Drawing", "Write and draw with the Scribe's pen", function()
    caption("A new drawing starts with its paper: blank, lined, dotted, grids, planners and more")
    step(function() require("gzreader_notes").draw(plugin()) end, 8)
    hold(4)
    step(function()
        local l = find("gz_paperlist")
        if l then
            local idx
            for i, paper in ipairs(l.papers or {}) do if paper.id == "dots" then idx = i end end
            l:tapped(idx or l:chosenIndex())
        end
    end, 3)
    step(function() local l = find("gz_paperlist"); if l then l:pick(l:chosenIndex()) end end, 8)
    caption("The pen: press lightly for a thin line, harder for a thicker one")
    step(function(E) E.pen(wave(0.30, 0.18, 0.82, function(f) return 120 + math.floor(3975 * f * f) end), 1.2) end, 4)
    hold(2)
    caption("Tilt the pen over and it draws wider, like a pencil on its side")
    step(function(E) E.pen(wave(0.40, 0.18, 0.82, function() return 2600 end, function(f) return math.floor(75 * f) end), 1.2) end, 4)
    hold(2)
    caption("Writing tools: pen, fountain pen, marker and pencil")
    step(function(E) penTool(E, "pen") end, 3)
    hold(2)
    step(function(E) penTool(E, "t-fountain") end, 3)
    step(function(E) local d = drawScreen(); if d then d:setFlyout(nil) end; E.pen(wave(0.50, 0.18, 0.82, function(f) return 400 + math.floor(3600 * math.sin(f * 3.14)) end), 1.2) end, 4)
    step(function(E) penTool(E, "pen") end, 3)
    step(function(E) penTool(E, "t-pencil") end, 3)
    step(function(E) local d = drawScreen(); if d then d:setFlyout(nil) end; E.pen(wave(0.58, 0.18, 0.82, function() return 2500 end), 1.2) end, 4)
    caption("On the Colorsoft, ink comes in colours")
    step(function(E) penTool(E, "pen") end, 3)
    step(function(E) penTool(E, "t-pen") end, 2)
    for k, col in ipairs({ "red", "blue", "green", "violet" }) do
        step(function(E)
            if not penTool(E, "c-" .. col) then
                penTool(E, "pen"); penTool(E, "c-" .. col)
            end
        end, 3)
        step(function(E)
            local d = drawScreen(); if d then d:setFlyout(nil) end
            local cx, cy = 0.22 + 0.18 * (k - 1), 0.70
            local pts = {}
            for i = 0, 18 do
                local a = i / 18 * 2 * math.pi
                pts[#pts + 1] = pt(cx + 0.06 * math.cos(a), cy + 0.045 * math.sin(a))
            end
            E.pen(pts, 0.8)
        end, 4)
    end
    caption("The highlighter goes under the ink")
    step(function(E) penTool(E, "highlighter") end, 3)
    step(function(E) local d = drawScreen(); if d then d:setFlyout(nil) end; E.pen(wave(0.30, 0.2, 0.7, function() return 2000 end), 1.0) end, 4)
    hold(2)
    caption("Turn the pen over to erase, or use the lasso to move, copy or tidy what you wrote")
    -- (the pen's other end across the pencil's line)
    step(function(E) E.pen({ pt(0.45, 0.55), pt(0.48, 0.61), pt(0.51, 0.55), pt(0.54, 0.61), pt(0.57, 0.55) }, 0.6, true) end, 4)
    step(function(E) penTool(E, "lasso") end, 4)
    -- (a loop round the red ring, then the ring taken lower down)
    step(function(E)
        local pts = {}
        for i = 0, 24 do
            local a = i / 24 * 2 * math.pi
            pts[#pts + 1] = pt(0.22 + 0.09 * math.cos(a), 0.70 + 0.065 * math.sin(a))
        end
        E.pen(pts, 1.0)
    end, 4)
    hold(2)
    step(function(E)
        local pts = {}
        for i = 0, 12 do pts[#pts + 1] = pt(0.22 + 0.02 * i / 12, 0.70 + 0.12 * i / 12) end
        E.pen(pts, 1.0)
    end, 4)
    hold(3)
    -- (back to the pen, and time for every tap to be handled before the screen closes:
    -- a tap still queued would land on Home behind it)
    step(function(E) penTool(E, "pen") end, 12)
    step(function() closeAbove() end, 8)
end)

chapter("journal", "Journal", "A prompt a day, typed or written", function()
    caption("The journal: a prompt each day, your mood, and what you did, saved to Memos")
    step(function() require("gzreader_notes").journal(plugin()) end, 8)
    hold(4)
    step(function(E)
        local j = find("gz_journal")
        local inp = j and j.input
        if inp and inp.dimen then E.tap({ inp.dimen.x + 40, inp.dimen.y + 60 }) end
    end, 4)
    for _i, chunk in ipairs({ "Walked to ", "the lake ", "with Maya. ", "The first ", "frost." }) do
        step(function() local j = find("gz_journal"); if j and j.input then j.input:addChars(chunk) end end, 1.5)
    end
    hold(3)
    step(function() closeAbove() end, 4)
end)

chapter("papers", "Paper and Planners", "Templates for every kind of page", function()
    caption("Papers like the Scribe's own: ruled, dotted, grids, music, checklists and more")
    step(function(E)
        E.list = require("gzreader_drawpages").showPapers{ current = "ruled", create = true, on_pick = function() end, on_back = function() end }
    end, 8)
    hold(4)
    caption("Planner books: a year, a day, goals or a budget as linked pages, in colour")
    step(function(E) if E.list then pcall(function() E.list:setTab("plan"); E.list:setGroup("Books") end) end end, 6)
    hold(4)
    caption("And about a hundred single pages: plans, trackers, money, health and fun")
    step(function(E) if E.list then pcall(function() E.list:setTab("plan") end) end end, 6)
    hold(3)
    step(function(E) if E.list then pcall(function() E.list:setTab("health") end) end end, 6)
    hold(3)
    step(function() closeAbove() end, 4)
end)

chapter("hub", "Device Hub", "One place for your household's Kindles", function()
    caption("The device hub: a small server of your own that every GZreader in your home joins")
    step(function()
        require("modules/settings/zen_settings_page").show(require("gzreader_tabs").zen(), { path = {
            { key = "text", value = "Accounts and services" } } })
    end, 10)
    hold(4)
    caption("Sign-ins come from the hub, so a new Kindle is set up in a minute")
    step(function()
        closeAbove()
        require("modules/settings/zen_settings_page").show(require("gzreader_tabs").zen(), { path = {
            { key = "text", value = "Accounts and services" }, { key = "text", value = "Device hub" } } })
    end, 10)
    hold(4)
    caption("Invite a friend on your hub to Word Tiles: each plays on their own Kindle, a turn at a time")
    step(function()
        closeAbove()
        local maya = tonumber(os.getenv("GZ_HUB_MAYA_ID"))
        -- (the table, once made: waiting for Maya, as the friends screen opens it)
        local function opened(room)
            local Board = require("gzreader_gameboardscreen")
            require(Board.HUB_GAMES.wordtiles.screen).show(plugin(), { room = room })
        end
        if maya then pcall(function() require("gzreader_gamefriends").invite(plugin(), "wordtiles", { maya }, opened, 3) end) end
    end, 14)
    hold(4)
    caption("Your online games and friends as cards: whose turn it is, the board so far, your wins against each friend")
    step(function() closeAbove(); pcall(function() require("gzreader_gamefriends").showGames(plugin()) end) end, 12)
    hold(4)
    step(function() closeAbove(); pcall(function() require("gzreader_gamefriends").show(plugin()) end) end, 12)
    hold(4)
    step(function() closeAbove() end, 4)
end)

-- the chapters, or the ones asked for
for _i, c in ipairs(chapter_list) do
    if next(ONLY) == nil or ONLY[c.id] then
        add({ fn = function(E) E.videoEvent("chapter", c.id, c.title, c.sub) end })
        c.steps()
    end
end
add({ fn = function(E) E.videoEvent("end") end, after = 2 })
return s
