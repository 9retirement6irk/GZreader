-- The audiobook player's Browse (Shelf → Browse): the server's audiobooks inside the player,
-- against BookOrbit's mock (tests/mock_bookorbit.py on 127.0.0.1:18096). One audiobook is written
-- into the library and "plays" (the player is stood in for: the emulator has no sound).
-- A screenshot of each step; <out>/audiobook-browse.txt (ok / FAIL lines).
--   GZ_EMU_MODEL=kt run.sh audiobook_browse.lua <out>
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function screen()
    local stack = require("ui/uimanager")._window_stack
    for i = #stack, 1, -1 do
        local w = stack[i].widget
        if w.gz_player and w.player and w.player.book then return w end
    end
end
local function players()
    local n = 0
    for _i, e in ipairs(require("ui/uimanager")._window_stack) do
        if e.widget.gz_player and e.widget.player then n = n + 1 end
    end
    return n
end
local function find(nav, pattern)
    for i, it in ipairs(nav.item_table) do
        if tostring(it.text):find(pattern) then return i end
    end
end
local KEY = "bok_" .. string.rep("a1B2c3D4e5", 4) .. "f6G7h8I9j"

add({ fn = function()
    local UIManager = require("ui/uimanager")
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIManager:close(w) end
    end
end, after = 6 })
add({ fn = function()
    local AB = require("gzreader_audiobook")
    local JSON = require("json")
    local p = plugin()
    check(p:connect("http://127.0.0.1:18096", "will-kindle", "hunter22", "bookorbit") == true, "signed in to BookOrbit's mock")
    p:setBookOrbitApiKey(KEY)
    local dir = p:libraryDir() .. "/.audiobooks/9101"
    os.execute("mkdir -p '" .. dir .. "'")
    local total = 9 * 3600000
    local chapters = {}
    for c = 1, 20 do chapters[c] = { title = "Chapter " .. c, startTimeMs = math.floor((c - 1) * total / 20) } end
    local f = io.open(dir .. "/audiobook.json", "wb")
    f:write(JSON.encode({ id = "9101", title = "The Salt Road", author = "Maren Holloway", narrator = "Tobias Quill", durationMs = total,
        chapters = chapters, files = { "audiobook.mp3" }, tracks = { { file = "audiobook.mp3", start = 0, durationMs = total } } }))
    f:close()
    f = io.open(dir .. "/audiobook.mp3", "wb"); f:write("ID3"); f:close()
    p.store.audiobooks = p.store.audiobooks or {}
    p.store.audiobooks["9101"] = { title = "The Salt Road", author = "Maren Holloway", pos_ms = math.floor(total * 0.3), updated = 300 }
    local P = AB.Player
    P.play = function(self) self.playing, self.paused = true, false; AB.current = self; return true end
    P.pause = function(self) self.playing, self.paused = false, true end
    P.resume = function(self) self.playing, self.paused = true, false end
    P.stop = function(self) self.playing, self.paused = false, false; if AB.current == self then AB.current = nil end end
    P.pull = function(_self, done) if done then done() end end
    P.push = function() end
    P.seekTo = function(self, g) self.fake_pos = g end
    P.globalPos = function(self) return self.fake_pos or self.pos or 0 end
    local sc = AB.open(p, AB.load(p, "9101"))
    sc.player:play()
    sc:onTabShelf()
end, after = 6 })
add({ shot = "1-shelf" })
add({ fn = function()
    local w = screen()
    w:shelfBrowse()
end, after = 6 })
add({ shot = "2-browse" })
add({ fn = function()
    local w = screen()
    local nav = w.nav
    check(w.browse == true and nav and #nav.item_table >= 4 and players() == 1, "Browse: the catalog's lists in the player (" .. tostring(nav and #nav.item_table) .. " lines), the player still open")
    check(w.player.playing, "the book keeps playing")
    local at = find(nav, "^All audiobooks") or find(nav, "audiobooks")
    check(at ~= nil, "All audiobooks is among them")
    require("gzreader_abbrowse").choose(w, at)
end, after = 12 })
add({ shot = "3-all" })
add({ fn = function()
    local w = screen()
    local nav = w.nav
    local at, first
    for i, it in ipairs(nav.item_table) do
        if it.book then at, first = i, it; break end
    end
    check(#nav.item_table_stack == 1 and first ~= nil, "All audiobooks: the server's (" .. #nav.item_table .. " lines), first “" .. tostring(first and first.text) .. "”")
    w:onFocusMove(nil, { key = "Down" })
    check(nav.sel == 2 or #nav.item_table == 1, "▼: the next line")
    require("gzreader_abbrowse").choose(w, at)
end, after = 10 })
add({ shot = "4-chosen" })
add({ fn = function()
    local UIManager = require("ui/uimanager")
    local top = UIManager._window_stack[#UIManager._window_stack].widget
    check(top ~= screen(), "an audiobook that isn't on the Kindle: its page, over the player (" .. tostring(top.name or top.title or "a page") .. ")")
    UIManager:close(top)
end, after = 5 })
add({ fn = function(E)
    local w = screen()
    check(w ~= nil and w.browse == true and #w.nav.item_table_stack == 1, "closed: the list again")
    w:onClose()
    check(#w.nav.item_table_stack == 0 and w.browse == true, "Back: the first lists")
    w:onClose()
    check(w.browse == false and w.mode == "shelf", "Back: the Shelf")
    local f = io.open(E.out .. "/audiobook-browse.txt", "wb")
    f:write(table.concat(lines, "\n") .. "\n"); f:close()
    for _i, l in ipairs(lines) do E.log[#E.log + 1] = l end
end, after = 4 })
add({ shot = "5-shelf-again" })
return s
