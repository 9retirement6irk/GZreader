-- Screenshots in colour, as a colour Kindle (Colorsoft, Scribe Colorsoft) shows GZreader:
-- docs/screenshots/colour/ (the README's, the wiki's and the landing page's top) and
-- docs/screenshots/models/colorsoft/ (the model picker's).
--
-- The emulator's screen is 8-bit grey, so a shot here is everything on screen painted again onto a
-- colour canvas, with colour switched on (the screen says it has colour, pictures decode in
-- colour). The colours are as GZreader paints them: stronger than a colour e-ink panel shows.
--
-- Needs the demo servers and a demo library with colour covers (demo/colour_covers.py):
--   demo/demo_grimmory.py <tests/mock_grimmory.py> <lib> 18080, demo/demo_plex.py <tests/mock_plex.py> <lib> 18090,
--   demo/mock_memos.py 18091 --sample, demo/mock_homeassistant.py 18095
--   GZ_SHOTS_LIB=<lib> GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader EMU_TIMEOUT=560 run.sh colour_shots.lua <out>
-- Then scale each <out>/<name>.png to 900 px wide into docs/screenshots/colour/. Names taken: <out>/shots.txt.
-- (Music and the audiobook player are stood in for: the emulator has no sound.)
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local LIB = os.getenv("GZ_SHOTS_LIB")
local MODEL = os.getenv("GZ_EMU_MODEL") or "k3"
local function UIM() return require("ui/uimanager") end
local function fm() return require("apps/filemanager/filemanager").instance end
local function plugin() return fm() and fm().gzreader end
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function closeTop(names)
    local st = UIM()._window_stack
    for i = #st, 1, -1 do
        local w = st[i].widget
        if not names or names[w.name] then UIM():close(w) end
    end
end
-- everything above Home closed (the file manager and Home stay)
local function closeAbove()
    local st = UIM()._window_stack
    for i = #st, 1, -1 do
        local w = st[i].widget
        if w.name ~= "home" and w ~= fm() then UIM():close(w) end
    end
end
local taken = {}
-- The emulator's screen is 8-bit grey. A colour shot is everything on screen painted again onto a
-- colour canvas, with colour switched on as a colour Kindle has it.
local function colourOn()
    local Screen = require("device").screen
    Screen.isColorEnabled = function() return true end
    Screen.isColorScreen = function() return true end
    require("gzreader_colour").enabled = function() return true end
    -- (pictures decode in colour: covers, wallpapers)
    local Device = require("device")
    Device.hasColorScreen = function() return true end
    pcall(function() require("ffi/mupdf").color = true end)
    pcall(function() require("ffi/pic").color = true end)
    pcall(function() require("document/canvascontext"):setColorRenderingEnabled(true) end)
end
local function cshot(E, name)
    local Blitbuffer = require("ffi/blitbuffer")
    local Screen = require("device").screen
    local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
    bb:fill(Blitbuffer.COLOR_WHITE)
    local ok, err = pcall(function()
        for _i, w in ipairs(UIM()._window_stack) do w.widget:paintTo(bb, w.x or 0, w.y or 0) end
    end)
    if not ok then E.say("shot", name, "failed:", tostring(err)) end
    bb:writePNG(E.out .. "/" .. name .. ".png")
    bb:free()
    taken[#taken + 1] = name .. (ok and "" or " FAILED")
    local f = io.open(E.out .. "/shots.txt", "w")
    if f then f:write(table.concat(taken, "\n") .. "\n"); f:close() end
end
local function shot(name, after)
    add({ wait = after or 1 })
    add({ fn = function(E) cshot(E, name) end, after = 1 })
end
local function home_dir() return G_reader_settings:readSetting("home_dir") or "/mnt/us/GZreader" end

-- past the setup guide, signed in to the demo servers, books copied in
add({ fn = function(E)
    closeTop({ ["setup guide"] = true, ["QR code screen"] = true })
    colourOn()
    local p = plugin()
    E.say("model", MODEL, "login", tostring(p.api:login("http://127.0.0.1:18080", "reader", "demo")))
    local Plex = require("gzreader_plex")
    Plex.TV = "http://127.0.0.1:18090"
    p.store.plex = p.store.plex or {}
    p.store.plex.token, p.store.plex.username = "plex-token", "Reader"
    pcall(function() return Plex:new(p.store.plex):connect("plex-token", "srv1") end)
    p.store.memos = { server = "http://127.0.0.1:18091", token = "memos-test-token", prefix = "/api/v1", user = "Reader" }
    if p.saveStore then p:saveStore() end
    -- the daily paper and the game board on Home's shelf, the paper made here
    -- from sample feeds (no network)
    pcall(function()
        require("gzreader_gameboard").applySetup(p, { gz_paper = true, gz_games = true })
        local Daily = require("gzreader_daily")
        Daily.fetch = function() return nil, "offline" end
        local function item(title, text, hours)
            return "<item><title>" .. title .. "</title><link>https://news.example.com/" .. title:gsub("%W", "-")
                .. "</link><description><![CDATA[" .. text .. "]]></description><pubDate>"
                .. os.date("!%a, %d %b %Y %H:%M:%S GMT", os.time() - hours * 3600) .. "</pubDate></item>"
        end
        local para = "<p>" .. string.rep("The committee met for three hours and agreed on most of it; the rest waits for spring, when the road over the pass is open again. ", 4) .. "</p>"
        local FEEDS = {
            world = { "Example World", "World", { "Seven ships seen off the northern lighthouse", "Council votes to keep the old bridge open through the winter", "Harvest festival moved indoors as rain sets in" } },
            science = { "Example Science", "Science", { "A comet returns after four hundred years", "Why moss grows faster on old slate roofs", "Bees remember the way home by the sun" } },
            books = { "Example Books", "Books", { "The novel that took forty years to finish", "A library on a boat calls at twelve islands", "Notes found in the margins of a borrowed atlas" } },
            good = { "Example Good News", "Good news", { "A town plants a tree for every child born this year", "Volunteers repair a hundred bicycles in a weekend" } },
        }
        local bodies, feeds = {}, {}
        for id, f in pairs(FEEDS) do
            local parts = { "<rss><channel><title>" .. f[1] .. "</title>" }
            for i, t in ipairs(f[3]) do parts[#parts + 1] = item(t, para, i * 2) end
            bodies[id] = table.concat(parts) .. "</channel></rss>"
            feeds[#feeds + 1] = { url = id, name = f[1], topic = f[2] }
        end
        table.sort(feeds, function(a, b) return a.url > b.url end)
        local edition = Daily.build(feeds, os.time(), function(url) return bodies[url] end)
        if edition then Daily.keep(edition); Daily.tried_at = os.time() end
        E.say("paper:", edition and Daily.count(edition) or "none")
    end)
    if LIB then
        for _i, id in ipairs({ 4, 1, 6, 2, 9, 3 }) do
            os.execute(string.format("cp '%s/%d.epub' '%s/' 2>/dev/null", LIB, id, home_dir()))
        end
        -- (read before, so Home's shelf has books: the oldest first, Persuasion opened last)
        for k, id in ipairs({ 3, 9, 2, 6, 1 }) do
            pcall(function() require("readhistory"):addItem(home_dir() .. "/" .. id .. ".epub", os.time() - 86400 * (6 - k)) end)
        end
        E.say("books copied to", home_dir())
    end
end, after = 8 })

add({ fn = function() require("apps/reader/readerui"):showReader(home_dir() .. "/4.epub") end, after = 30 })
add({ fn = function()
    local Event = require("ui/event")
    local r = require("apps/reader/readerui").instance
    if r then r:handleEvent(Event:new("GotoViewRel", 2)) end
end, after = 5 })
add({ fn = function() local r = require("apps/reader/readerui").instance; if r then r:onHome() end end, after = 14 })
add({ fn = function() closeAbove() end, after = 4 })
shot("home", 2)
add({ fn = function() require("gzreader_panel").show(plugin()) end, after = 6 })
shot("home-menu")
add({ fn = function() closeTop({ ["gzreader quick panel"] = true }) end, after = 3 })
-- the Catalog's pages (the Bookshelf view: a bookshop)
local function browser() return require("gzreader_browser").current end
add({ fn = function() plugin():onShowGrimmoryLibrary() end, after = 16 })
shot("catalog-books", 2)
add({ fn = function() browser():openSection("audiobooks") end, after = 12 })
shot("catalog-audiobooks", 2)
add({ fn = function() browser():openSection("music") end, after = 12 })
shot("catalog-music", 2)
add({ fn = function() browser():openSection("books") end, after = 8 })
-- a book's page
add({ fn = function(E)
    local b = browser()
    b:openPaged("All books", { sort = "title", dir = "asc" })
end, after = 12 })
add({ fn = function(E)
    local m = browser().menu
    for _i, it in ipairs(m.item_table) do
        if it.book and it.book.id == 7 and it.callback then return it.callback() end
    end
    for _i, it in ipairs(m.item_table) do if it.book and it.callback then return it.callback() end end
end, after = 14 })
shot("download-confirm", 2)
add({ fn = function()
    local b = browser()
    closeAbove()
    if b and b.menu then UIM():close(b.menu) end
end, after = 5 })
-- Downloads on shelves
add({ fn = function() local open = rawget(_G, "__ZEN_UI_NAVBAR_OPEN_TAB"); open("books") end, after = 12 })
shot("downloads-shelf", 2)
-- the widget board's Library (Downloads and the Catalog as one tab)
add({ fn = function() require("gzreader_homeboard").set(true) end, after = 16 })
add({ fn = function()
    G_reader_settings:saveSetting("gzreader_library_view", "mosaic_image")
    if browser() then require("gzreader_library").again(browser()) end
end, after = 14 })
shot("library", 2)
add({ fn = function() require("gzreader_homeboard").set(false) end, after = 12 })
add({ fn = function() closeAbove(); local open = rawget(_G, "__ZEN_UI_NAVBAR_OPEN_TAB"); open("home") end, after = 10 })
-- the daily paper, the game board
add({ fn = function() require("gzreader_dailyscreen").show(plugin()) end, after = 10 })
shot("paper", 2)
add({ fn = function() closeAbove() end, after = 4 })
add({ fn = function() require("gzreader_gameboardscreen").show(plugin()) end, after = 10 })
shot("games", 2)
add({ fn = function() closeAbove() end, after = 4 })
-- Notes
add({ fn = function() require("gzreader_notes").show(plugin()) end, after = 12 })
shot("notes-board", 2)
add({ fn = function() closeAbove() end, after = 4 })
-- Home as a widget board
add({ fn = function() require("gzreader_homeboard").set(true) end, after = 16 })
shot("board", 2)
add({ fn = function() require("gzreader_homeboard").set(false) end, after = 10 })

-- ===== part 2: the players, the bookshelf theme, the House tab, Word Tiles, a drawing =====
-- Music: a small library on disk, an album "playing" (the emulator has no sound)
add({ fn = function(E)
    local Music = require("gzreader_music")
    local p = plugin()
    local MLIB = "/tmp/gz-colour-shots-music"
    local ALBUMS = {
        { "Low Tide", "The Gullwings", 2019, { "Sandbar", "Saltwater Radio", "Gulls", "Driftwood", "Tidepool", "Lighthouse Keeper", "Undertow", "Pier at Night" }, "plex-501.jpg" },
        { "Harbour Lights", "The Gullwings", 1996, { "Fog Horn", "High Water", "Night Ferry", "Lanterns Out" }, "plex-502.jpg" },
        { "Night Trains", "Odette Farrow", 1998, { "Last Tram", "Half Past Rain", "Silver Thread" }, "plex-503.jpg" },
        { "Paper Boats", "Brindle Coast", 2008, { "Paper Boats", "Small Hours Waltz", "Shell Collection" }, "plex-504.jpg" },
    }
    Music.plex = function() return { isConnected = function() return true end } end
    Music.root = function() return MLIB end
    require("gzreader_touch").player = function() return true end
    os.execute("rm -rf " .. MLIB)
    for i, a in ipairs(ALBUMS) do
        local c = { dir = MLIB .. "/album-" .. i, kind = "album", key = tostring(i), title = a[1], artist = a[2], year = a[3], added = 1000 - i, tracks = {} }
        os.execute("mkdir -p " .. c.dir)
        if LIB then os.execute("cp '" .. LIB .. "/" .. a[5] .. "' " .. c.dir .. "/cover.jpg 2>/dev/null") end
        for j, t in ipairs(a[4]) do
            local file = string.format("%02d.mp3", j)
            local f = io.open(c.dir .. "/" .. file, "wb"); f:write("ID3"); f:close()
            c.tracks[j] = { key = tostring(i * 100 + j), title = t, duration = (170 + 13 * j) * 1000, file = file, base = string.format("%02d", j) }
        end
        Music.save(c)
    end
    Music.Player.play = function(self) self.playing, self.paused, self.waiting = true, false, false; Music.current = self; return true end
    Music.Player.position = function(self) return (self.pos or 0) > 0 and self.pos or 72000 end
    Music.Player.toggle = function(self) self.playing = not self.playing end
    Music.Player.seekTo = function(self, ms) self.pos = ms end
    local list = require("gzreader_mixtape").albums(p)
    local ok, err = pcall(function()
        local pl = Music.Player:new(p, list[1], 2)
        pl:play()
    end)
    E.say("music player:", tostring(ok), tostring(err))
    require("gzreader_cdscreen").show(p, { library = false })
end, after = 10 })
shot("cd-player", 2)
add({ fn = function() closeAbove(); pcall(function() require("gzreader_music").current = nil end) end, after = 4 })
-- an audiobook part heard
add({ fn = function(E)
    local AB = require("gzreader_audiobook")
    local JSON = require("json")
    local p = plugin()
    local dir = AB.dir(p, "9101")
    os.execute("mkdir -p '" .. dir .. "'")
    if LIB then os.execute("cp '" .. LIB .. "/a101.jpg' '" .. dir .. "/cover.jpg' 2>/dev/null") end
    local total = 9 * 3600000
    local chapters = {}
    for c = 1, 20 do chapters[c] = { title = "Chapter " .. c, startTimeMs = math.floor((c - 1) * total / 20) } end
    local f = io.open(dir .. "/audiobook.json", "wb")
    f:write(JSON.encode({ id = "9101", title = "Treasure Island", author = "Robert Louis Stevenson", narrator = "A. Reader", durationMs = total,
        chapters = chapters, files = { "audiobook.mp3" }, tracks = { { file = "audiobook.mp3", start = 0, durationMs = total } } }))
    f:close()
    f = io.open(dir .. "/audiobook.mp3", "wb"); f:write("ID3"); f:close()
    p.store.audiobooks = p.store.audiobooks or {}
    p.store.audiobooks["9101"] = { title = "Treasure Island", author = "Robert Louis Stevenson", pos_ms = math.floor(total * 0.3), updated = 300 }
    local P = AB.Player
    P.play = function(self) self.playing, self.paused = true, false; AB.current = self; return true end
    P.pause = function(self) self.playing, self.paused = false, true end
    P.resume = function(self) self.playing, self.paused = true, false end
    P.stop = function(self) self.playing, self.paused = false, false; if AB.current == self then AB.current = nil end end
    P.pull = function(_self, done) if done then done() end end
    P.push = function() end
    P.seekTo = function(self, g) self.fake_pos = g end
    P.globalPos = function(self) return self.fake_pos or self.pos or 0 end
    local ok, err = pcall(function()
        local sc = AB.open(p, AB.load(p, "9101"))
        sc.player:play()
    end)
    E.say("audiobook player:", tostring(ok), tostring(err))
end, after = 10 })
shot("audiobook-player", 2)
add({ fn = function() closeAbove(); pcall(function() require("gzreader_audiobook").current = nil end) end, after = 4 })
-- the Bookshelf theme screen
add({ fn = function(E) local ok, err = pcall(function() require("gzreader_shelfpreview").show() end); E.say("theme:", tostring(ok), tostring(err)) end, after = 15 })
shot("bookshelf-theme", 2)
add({ fn = function() closeAbove() end, after = 4 })
-- the House tab (demo/mock_homeassistant.py on 18095)
add({ fn = function(E)
    local ok, err = require("gzreader_homeassistant").connect(plugin(), "127.0.0.1:18095", "ha-test-token")
    E.say("house:", tostring(ok), tostring(err))
end, after = 8 })
add({ fn = function() require("gzreader_house").show(plugin()) end, after = 14 })
shot("house", 2)
add({ fn = function()
    local House = require("gzreader_house")
    if House.instance and House.instance.menu then UIM():close(House.instance.menu) end
    closeAbove()
end, after = 4 })
-- Word Tiles: a game against the computer, a word laid
add({ fn = function(E) E.board = require("gzreader_gameboardscreen").show(plugin()) end, after = 10 })
add({ fn = function(E)
    local ok, err = pcall(function()
        local WT = require("gzreader_wordtiles")
        for _i, c in ipairs(E.board.cards) do if c.kind == "wordtiles" then c.run() end end
        local st = UIM()._window_stack
        for _r, row in ipairs(st[#st].widget.buttons or {}) do for _c, bt in ipairs(row) do if bt.text == "New game vs computer" then bt.callback() end end end
        local h = require("gzreader_wordtilesscreen").instance
        local g = select(2, WT.state(plugin()))
        g.racks[1], g.turn = "WORDSEQ", 1
        if h then h.tray, h.rack_seen = {}, nil; h:sync(); h:redraw(true) end
    end)
    E.say("word tiles:", tostring(ok), tostring(err))
end, after = 8 })
shot("word-tiles", 2)
add({ fn = function() closeAbove() end, after = 4 })
-- a drawing
add({ fn = function(E) require("gzreader_notes").draw(plugin()) end, after = 6 })
add({ fn = function(E)
    local w = top()
    if w and w.name == "gz_paperlist" and w.pick then w:pick(w:chosenIndex()) end
end, after = 6 })
local function stroke(pts)
    add({ fn = function(E)
        local Device = require("device")
        local W, H = Device.screen:getWidth(), Device.screen:getHeight()
        local px = {}
        for i, p in ipairs(pts) do px[i] = { math.floor(W * p[1]), math.floor(H * p[2]) } end
        E.finger(px, 0.5)
    end, after = 2.5 })
end
stroke({ { 0.30, 0.55 }, { 0.30, 0.78 }, { 0.62, 0.78 }, { 0.62, 0.55 } })
stroke({ { 0.27, 0.56 }, { 0.46, 0.40 }, { 0.65, 0.56 } })
stroke({ { 0.42, 0.78 }, { 0.42, 0.67 }, { 0.50, 0.67 }, { 0.50, 0.78 } })
local sun = {}
for k = 0, 16 do
    local a = k / 16 * 2 * math.pi
    sun[#sun + 1] = { 0.78 + 0.07 * math.cos(a), 0.25 + 0.052 * math.sin(a) }
end
stroke(sun)
shot("drawing", 3)
return s
