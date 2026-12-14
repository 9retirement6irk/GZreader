-- The audiobook player and its four pages (Shelf, Chapters, Timer, Listening) on any model
-- (kt or pw3 for touch, k3/dx for keys): three audiobooks are written into the library's
-- .audiobooks folder and one "plays" (the player is stood in for: the emulator has no sound),
-- so no servers are needed. A screenshot of each page; <out>/audiobook-tabs.txt (ok / FAIL lines).
--   GZ_EMU_MODEL=kt [GZ_PLAYER_COVER=cover.jpg] run.sh audiobook_player_tabs.lua <out>
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function plugin()
    local fm = require("apps/filemanager/filemanager").instance
    return fm and fm.gzreader
end
local function screen()
    local stack = require("ui/uimanager")._window_stack
    for i = #stack, 1, -1 do
        local w = stack[i].widget
        if w.gz_player and w.player and w.player.book then return w end
    end
end
local BOOKS = {
    { id = "9101", title = "The Salt Road", author = "Maren Holloway", narrator = "Tobias Quill", hours = 9.2, chapters = 31, pos = 0.34, updated = 300 },
    { id = "9102", title = "Winter Orchard", author = "Ines Varga", narrator = "Ruth Calder", hours = 6.5, chapters = 18, pos = 0.6, updated = 200 },
    { id = "9103", title = "A Field Guide to Quiet", author = "Owen Lark", narrator = "Owen Lark", hours = 4.1, chapters = 12, pos = 0, updated = 100 },
}

add({ fn = function()
    local UIManager = require("ui/uimanager")
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIManager:close(w) end
    end
    local AB = require("gzreader_audiobook")
    local JSON = require("json")
    local p = plugin()
    local lib = p:libraryDir()
    p.store.audiobooks = p.store.audiobooks or {}
    p.store.audiobook_sort = nil
    for i, b in ipairs(BOOKS) do
        local dir = lib .. "/.audiobooks/" .. b.id
        os.execute("mkdir -p '" .. dir .. "'")
        local total = math.floor(b.hours * 3600000)
        local chapters = {}
        local names = { "The Ferry", "Low Water", "A Letter from Home", "The Lamp Room", "Salt and Iron", "What the Tide Left" }
        for c = 1, b.chapters do
            chapters[c] = { title = "Chapter " .. c .. ": " .. names[(c - 1) % #names + 1], startTimeMs = math.floor((c - 1) * total / b.chapters) }
        end
        local f = io.open(dir .. "/audiobook.json", "wb")
        f:write(JSON.encode({ id = b.id, title = b.title, author = b.author, narrator = b.narrator, durationMs = total, chapters = chapters,
            files = { "audiobook.mp3" }, tracks = { { file = "audiobook.mp3", start = 0, durationMs = total } },
            description = "A story written for the emulator." }))
        f:close()
        f = io.open(dir .. "/audiobook.mp3", "wb"); f:write("ID3"); f:close()
        if i == 1 and os.getenv("GZ_PLAYER_COVER") then os.execute("cp '" .. os.getenv("GZ_PLAYER_COVER") .. "' '" .. dir .. "/cover.jpg'") end
        p.store.audiobooks[b.id] = { title = b.title, author = b.author, pos_ms = math.floor(total * b.pos), updated = b.updated }
    end
    -- (no sound in the emulator: a player that says it plays, and no server to ask)
    local P = AB.Player
    P.play = function(self) self.playing, self.paused = true, false; AB.current = self; return true end
    P.pause = function(self) self.playing, self.paused = false, true end
    P.resume = function(self) self.playing, self.paused = true, false end
    P.stop = function(self) self.playing, self.paused = false, false; if AB.current == self then AB.current = nil end end
    P.pull = function(_self, done) if done then done() end end
    P.push = function() end
    P.seeks = {}
    P.seekTo = function(self, g) P.seeks[#P.seeks + 1] = g; self.fake_pos = g end
    P.globalPos = function(self) return self.fake_pos or self.pos or 0 end
    local book = AB.load(p, "9101")
    local sc = AB.open(p, book)
    sc.player:play(); sc:refresh()
end, after = 6 })
add({ shot = "1-listening" })
add({ fn = function()
    local w = screen()
    local P = require("gzreader_audiobook").Player
    check(w ~= nil and w.mode == "now", "opens on Listening")
    check(w and w.player.playing, "and plays")
    w:onFwd30(); w:onFwd30()
    check(#P.seeks == 0 and w.skip_target ~= nil, "30 s on twice: gathered, nothing sought yet")
end, after = 3 })
add({ fn = function()
    local P = require("gzreader_audiobook").Player
    local w = screen()
    check(#P.seeks == 1, "then one seek, 60 s on (" .. #P.seeks .. ")")
    w:onChapters()
end, after = 4 })
add({ shot = "2-chapters" })
add({ fn = function()
    local w = screen()
    local AB = require("gzreader_audiobook")
    local cur = AB.chapterAt(w.player.book, w.player:globalPos())
    check(w.mode == "chapters" and w.rows and w.rows >= 2, "Chapters: " .. tostring(w.rows) .. " rows a page, chapter " .. cur .. " playing")
    w:onFocusMove(nil, { key = "Down" })
    check(w.ch_sel == cur + 1, "▼: the next chapter chosen")
    w:onFocusPress()
    check(AB.chapterAt(w.player.book, w.player:globalPos()) == cur + 1 and w.ch_sel == nil, "Press: it plays from there")
    w:onSleep()
end, after = 4 })
add({ shot = "3-timer-off" })
add({ fn = function()
    local w = screen()
    check(w.mode == "timer" and w:timerMinutes() == 0, "Timer: off")
    w:onFocusMove(nil, { key = "Right" }); w:onFocusMove(nil, { key = "Right" })
    w:onFocusMove(nil, { key = "Right" }); w:onFocusMove(nil, { key = "Right" })
    w:onFocusMove(nil, { key = "Right" }); w:onFocusMove(nil, { key = "Right" })
    check(w:timerMinutes() == 30 and w.player.sleep_at ~= nil, "▶ six times: 30 minutes, set as you go")
end, after = 4 })
add({ shot = "4-timer-30" })
add({ fn = function()
    local w = screen()
    w:timerChapter()
    check(w.player.sleep_end_of_chapter ~= nil and w.player.sleep_at == nil, "End of this chapter")
end, after = 4 })
add({ shot = "5-timer-chapter" })
add({ fn = function()
    local w = screen()
    w:timerOff()
    check(not w.player.sleep_at and not w.player.sleep_end_of_chapter, "Turn it off")
    w:onTabShelf()
end, after = 5 })
add({ shot = "6-shelf" })
add({ fn = function()
    local w = screen()
    local list = w:shelfList()
    check(w.mode == "shelf" and #list >= 3, "Shelf: " .. #list .. " audiobooks on this Kindle")
    check(list[w.shelf_at].book.id == "9101", "the one playing at the front")
    w:onFocusMove(nil, { key = "Right" })
end, after = 4 })
add({ shot = "7-shelf-next" })
add({ fn = function()
    local w = screen()
    check(w:shelfList()[w.shelf_at].book.id ~= "9101", "▶: the next book to the front")
    w:shelfSort()
    check(plugin().store.audiobook_sort == "title" and w:shelfList()[1].book.title <= w:shelfList()[2].book.title, "By title")
    w:shelfSort()
    w:onClose()
    check(w.mode == "now", "Back: Listening again")
    w:onToggle()
end, after = 4 })
add({ shot = "8-paused" })
add({ fn = function()
    local w = screen()
    check(not w.player.playing, "paused")
    w:onTabShelf()
    w:onFocusMove(nil, { key = "Right" })
    w:onFocusPress()
end, after = 6 })
add({ shot = "9-another-book" })
add({ fn = function(E)
    local w = screen()
    local AB = require("gzreader_audiobook")
    check(w ~= nil and w.player.book.id ~= "9101" and w.mode == "now", "Press on another book: that one opens, on Listening")
    w.player:play()
    w:onClose()
    check(AB.current ~= nil and AB.current.screen == nil, "Back: closed, still playing")
    local f = io.open(E.out .. "/audiobook-tabs.txt", "wb")
    f:write(table.concat(lines, "\n") .. "\n"); f:close()
    for _i, l in ipairs(lines) do E.log[#E.log + 1] = l end
end, after = 2 })
return s
