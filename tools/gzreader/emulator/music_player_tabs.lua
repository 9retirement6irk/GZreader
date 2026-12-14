-- Music's player and its four pages (Collection, Radio, Mixtapes, Playing) on any model
-- (kt or pw3 for touch, k3/dx for keys): a small library is written to /tmp, an album
-- "plays" (the player is stood in for: the emulator has no sound) and Plex is stood in
-- for, so no servers are needed. A screenshot of each page; <out>/player-tabs.txt (ok / FAIL lines).
--   GZ_EMU_MODEL=kt [GZ_PLAYER_COVER=cover.jpg] run.sh music_player_tabs.lua <out>
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function plugin()
    local fm = require("apps/filemanager/filemanager").instance
    return fm and fm.gzreader
end
local function cd() return package.loaded["gzreader_cdscreen"] and package.loaded["gzreader_cdscreen"].instance end
local LIB = "/tmp/gz-player-tabs"
local ALBUMS = {
    { "Low Tide", "The Gullwings", 2019, { "Sandbar", "Saltwater Radio", "Gulls", "Driftwood", "Tidepool", "Lighthouse Keeper", "Undertow", "Pier at Night" } },
    { "Harbour Lights", "The Gullwings", 1996, { "Fog Horn", "High Water", "Night Ferry", "Lanterns Out" } },
    { "Night Trains", "Odette Farrow", 1998, { "Last Tram", "Half Past Rain", "Silver Thread" } },
    { "Paper Boats", "Brindle Coast", 2008, { "Paper Boats", "Small Hours Waltz", "Shell Collection" } },
}

add({ fn = function()
    local UIManager = require("ui/uimanager")
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIManager:close(w) end
    end
    local Music = require("gzreader_music")
    local Mix = require("gzreader_mixtape")
    local p = plugin()
    p.store.plex = { username = "reader", server = { name = "Home Server" } }
    p.store.mixtapes, p.store.music_favs, p.store.music_sort = nil, nil, nil
    Music.plex = function() return { isConnected = function() return true end } end
    Music.root = function() return LIB end
    require("gzreader_touch").player = function() return true end
    os.execute("rm -rf " .. LIB)
    for i, a in ipairs(ALBUMS) do
        local c = { dir = LIB .. "/album-" .. i, kind = "album", key = tostring(i), title = a[1], artist = a[2], year = a[3], added = 1000 - i, tracks = {} }
        os.execute("mkdir -p " .. c.dir)
        if i == 1 and os.getenv("GZ_PLAYER_COVER") then os.execute("cp '" .. os.getenv("GZ_PLAYER_COVER") .. "' " .. c.dir .. "/cover.jpg") end
        for j, t in ipairs(a[4]) do
            local file = string.format("%02d.mp3", j)
            local f = io.open(c.dir .. "/" .. file, "wb"); f:write("ID3"); f:close()
            c.tracks[j] = { key = tostring(i * 100 + j), title = t, duration = (170 + 13 * j) * 1000, file = file, base = string.format("%02d", j) }
        end
        Music.save(c)
    end
    -- (no sound in the emulator: a player that says it plays)
    Music.Player.play = function(self) self.playing, self.paused, self.waiting = true, false, false; Music.current = self; return true end
    Music.Player.position = function(self) return (self.pos or 0) > 0 and self.pos or 72000 end
    Music.Player.toggle = function(self) self.playing = not self.playing end
    Music.Player.seeks = {}
    Music.Player.seekTo = function(self, ms) Music.Player.seeks[#Music.Player.seeks + 1] = ms; self.pos = ms end
    local list = Mix.albums(p)
    local id = Mix.create(p, "Saturday mix")
    for _i, c in ipairs(list) do for j, t in ipairs(c.tracks) do if j <= 2 then Mix.add(p, id, Mix.ref(c, t)) end end end
    Mix.toggleFav(p, Mix.ref(list[1], list[1].tracks[1]))
    require("gzreader_cdscreen").show(p, { library = true })
end, after = 6 })
add({ shot = "1-collection" })
add({ fn = function()
    local w = cd()
    check(w and w.mode == "library" and not w.browse and #w:collection() == 4, "opens on the Collection with nothing playing: 4 albums in the stack")
    w:onNextKey()
    check(w.at == 2, "▶: the next album to the front")
    w:onPrevKey()
    w:onPlay()
end, after = 5 })
add({ shot = "2-playing" })
add({ fn = function()
    local w = cd()
    local pl = require("gzreader_music").current
    check(w.mode == "now" and pl and pl.c.title == "Low Tide", "Press: the album at the front plays, on the Playing page")
    w:onNextKey(); w:onNextKey()
end, after = 3 })
add({ fn = function()
    local seeks = require("gzreader_music").Player.seeks
    check(#seeks == 1 and seeks[1] == 92000, "▶ twice on Playing: one seek, 20 s on (" .. table.concat(seeks, ",") .. ")")
    cd():onUpNext()
end, after = 4 })
add({ shot = "3-up-next" })
add({ fn = function()
    local w = cd()
    check(w.queue_open and w.rows and w.rows >= 2, "Up next: the queue in the disc's place, " .. tostring(w.rows) .. " rows a page")
    w:onUpNext()
    w:onTabRadio()
end, after = 4 })
add({ shot = "4-radio" })
add({ fn = function()
    local w = cd()
    local stations = w:stations()
    check(w.mode == "radio" and #stations >= 4, "Radio: " .. #stations .. " stations from what's on the Kindle")
    w:onNextKey()
    w:onPlay()
end, after = 5 })
add({ shot = "5-radio-on-air" })
add({ fn = function()
    local tuned = require("gzreader_mixtape").tuned()
    check(tuned ~= nil and tuned.id == "fresh", "tuned to the second station: " .. tostring(tuned and tuned.name))
    cd():onTabTapes()
end, after = 4 })
add({ shot = "6-mixtape" })
add({ fn = function()
    local w = cd()
    local tapes, tape, songs = w:tapes()
    check(w.mode == "tapes" and #tapes == 2 and tape.name == "Saturday mix" and #songs == 8, "Mixtapes: yours (8 songs) and Favourites")
    w.tape_edit, w.tape_pick = true, 2
    w:moveSong(-1)
end, after = 4 })
add({ shot = "7-mixtape-order" })
add({ fn = function()
    local w = cd()
    check(w.tape_pick == 1 and w.tape_songs == nil or (w.tape_songs and w.tape_songs[1].title == "Saltwater Radio"), "Order: the song picked moved up")
    w:onClose()
    w:onTabLibrary()
    w:onLibrary()
end, after = 4 })
add({ shot = "8-browse" })
add({ fn = function()
    local w = cd()
    check(w.browse and w.nav and #w.nav.item_table >= 5, "Browse: the Music tab's lists")
    w:onClose()
    check(not w.browse, "Back: the stack again")
    w:onTabNow()
end, after = 4 })
add({ shot = "9-playing-radio" })
add({ fn = function(E)
    local f = io.open(E.out .. "/player-tabs.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
