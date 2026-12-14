--[[--
The music player's collection, mixtapes, favourites and radio
(gzreader_cdscreen.lua draws them): all of it from the music that's on the
Kindle (gzreader_music.lua's downloads), so it works with Wi-Fi off.

- The collection: the albums and playlists downloaded, sorted, with how
  many artists, albums and songs; the album of the day.
- A song is named by where it is: { src = its album's folder name, key =
  its key there }. Favourites and mixtapes keep such names
  (plugin.store.music_favs = { ["<src>/<key>"] = true },
  plugin.store.mixtapes = { { id, name, made, refs = { … } } }), so a song
  whose album is deleted from the Kindle just drops out until it's back.
- A mixtape: your own (made here, in your order), Favourites (the songs
  hearted), or a Plex playlist that's downloaded (its order can be changed
  here; Plex keeps its own).
- Radio: stations made from what's on the Kindle (everything, the newest,
  favourites, a decade, each mixtape), each with a place on the dial. A
  station is always on: its songs are put in an order for the day, and the
  clock says which one is on air and how far in, so tuning away and back
  finds it further along.

What plays is a collection made on the spot (kind "mixtape" or "radio",
its songs' paths written from the music folder, as Music.shuffleAll's),
played by the music player like any album.
]]

local _ = require("gettext")
local T = require("ffi/util").template

local Mix = {
    SORTS = { "added", "title", "artist" },
    DIAL_FROM = 88.1, DIAL_TO = 107.9,
    FAVS = "favourites",
}

local function Music() return require("gzreader_music") end

local function sub(c) return tostring(c.dir or ""):match("[^/]+$") or "" end

---------------------------------------------------------------- the collection

--- The albums and playlists on the Kindle (not what's made here), newest first.
function Mix.albums(plugin)
    local out = {}
    for _i, c in ipairs(Music().downloaded(plugin)) do
        if c.kind == "album" or c.kind == "playlist" then out[#out + 1] = c end
    end
    return out
end

--- How many artists, albums and songs a list of collections holds (pure).
function Mix.counts(list)
    local artists, n_artists, albums, songs = {}, 0, 0, 0
    for _i, c in ipairs(list or {}) do
        if c.kind == "album" then albums = albums + 1 end
        for _j, t in ipairs(c.tracks or {}) do
            songs = songs + 1
            local a = t.artist or c.artist
            if a and a ~= "" and not artists[a:lower()] then artists[a:lower()] = true; n_artists = n_artists + 1 end
        end
    end
    return { artists = n_artists, albums = albums, songs = songs }
end

--- A copy of `list` sorted by `how`: "added" (newest first), "title", "artist" (pure).
function Mix.sorted(list, how)
    local out = {}
    for i, c in ipairs(list or {}) do out[i] = c end
    local function low(s) return tostring(s or ""):lower() end
    if how == "title" then
        table.sort(out, function(a, b) return low(a.title) < low(b.title) end)
    elseif how == "artist" then
        table.sort(out, function(a, b)
            if low(a.artist) ~= low(b.artist) then return low(a.artist) < low(b.artist) end
            return low(a.title) < low(b.title)
        end)
    else
        table.sort(out, function(a, b)
            if (a.added or 0) ~= (b.added or 0) then return (a.added or 0) > (b.added or 0) end
            return low(a.title) < low(b.title)
        end)
    end
    return out
end

function Mix.sortName(how)
    return ({ added = _("Newest"), title = _("By title"), artist = _("By artist") })[how] or _("Newest")
end

--- The sort after `how`.
function Mix.nextSort(how)
    for i, s in ipairs(Mix.SORTS) do if s == how then return Mix.SORTS[i % #Mix.SORTS + 1] end end
    return Mix.SORTS[2]
end

--- Which of `n` albums is the album of the day (`now`: a time; the same all day, another tomorrow). 0 with none.
function Mix.ofTheDay(n, now)
    if not n or n < 1 then return 0 end
    local d = os.date("*t", now or os.time())
    return (d.year * 372 + d.month * 31 + d.day) * 7 % n + 1
end

---------------------------------------------------------------- songs by name

--- A song's name: where it is. `c` its album (or what plays: then the song carries its own `src`).
function Mix.ref(c, t)
    if type(t) ~= "table" then return nil end
    local src = t.src or (c and sub(c)) or ""
    local key = t.ref_key or t.key or t.base or t.file
    if src == "" or not key then return nil end
    return { src = src, key = tostring(key) }
end

function Mix.refId(ref) return ref and (ref.src .. "/" .. ref.key) or nil end

--- The songs named by `refs`, ready to play: copies with their paths written from the music folder, each
--- carrying its `src` and `ref_key`, its album as `album` and the album's artist when it has none. Songs
--- whose album isn't on the Kindle are left out. `list`: the collections to look in (Mix.albums).
function Mix.songs(list, refs)
    local by = {}
    for _i, c in ipairs(list or {}) do by[sub(c)] = c end
    local out = {}
    for _i, ref in ipairs(refs or {}) do
        local c = type(ref) == "table" and by[ref.src] or nil
        if c then
            for _j, t in ipairs(c.tracks or {}) do
                if tostring(t.key or t.base or t.file) == ref.key and Music().trackReady(c, t) then
                    local copy = {}
                    for k, v in pairs(t) do copy[k] = v end
                    if copy.chunks then copy.chunks = { dir = ref.src .. "/" .. copy.chunks.dir, starts = copy.chunks.starts } end
                    if copy.file then copy.file = ref.src .. "/" .. copy.file end
                    copy.src, copy.ref_key = ref.src, ref.key
                    copy.artist = copy.artist or c.artist
                    copy.album = copy.album or c.title
                    out[#out + 1] = copy
                    break
                end
            end
        end
    end
    return out
end

--- Every song in `list`, by name.
function Mix.allRefs(list)
    local refs = {}
    for _i, c in ipairs(list or {}) do
        for _j, t in ipairs(c.tracks or {}) do refs[#refs + 1] = Mix.ref(c, t) end
    end
    return refs
end

---------------------------------------------------------------- favourites

local function favs(plugin)
    plugin.store.music_favs = type(plugin.store.music_favs) == "table" and plugin.store.music_favs or {}
    return plugin.store.music_favs
end

function Mix.isFav(plugin, ref)
    local id = Mix.refId(ref)
    return id ~= nil and favs(plugin)[id] ~= nil
end

--- Heart a song or take the heart off: whether it's a favourite now.
function Mix.toggleFav(plugin, ref)
    local id = Mix.refId(ref)
    if not id then return false end
    local f = favs(plugin)
    if f[id] then f[id] = nil else f[id] = os.time() end
    plugin:save()
    return f[id] ~= nil
end

--- The favourites, the first hearted first.
function Mix.favRefs(plugin)
    local list = {}
    for id, at in pairs(favs(plugin)) do
        local src, key = id:match("^([^/]+)/(.+)$")
        if src then list[#list + 1] = { src = src, key = key, at = tonumber(at) or 0 } end
    end
    table.sort(list, function(a, b) if a.at ~= b.at then return a.at < b.at end return (a.src .. a.key) < (b.src .. b.key) end)
    return list
end

---------------------------------------------------------------- mixtapes

local function own(plugin)
    plugin.store.mixtapes = type(plugin.store.mixtapes) == "table" and plugin.store.mixtapes or {}
    return plugin.store.mixtapes
end

--- Every mixtape: yours (the newest first), Favourites when songs are hearted, then the Plex playlists on
--- the Kindle. Each { id, name, kind = "own" | "favs" | "plex", refs (own, favs) or c (plex) }.
function Mix.tapes(plugin, list)
    list = list or Mix.albums(plugin)
    local out = {}
    for _i, m in ipairs(own(plugin)) do
        if type(m) == "table" and m.id then out[#out + 1] = { id = m.id, name = m.name or "?", kind = "own", refs = m.refs or {}, made = m.made } end
    end
    table.sort(out, function(a, b) return (a.made or 0) > (b.made or 0) end)
    local f = Mix.favRefs(plugin)
    if #f > 0 then out[#out + 1] = { id = Mix.FAVS, name = _("Favourites"), kind = "favs", refs = f } end
    for _i, c in ipairs(list) do
        if c.kind == "playlist" then out[#out + 1] = { id = "plex:" .. tostring(c.key), name = c.title or "?", kind = "plex", c = c } end
    end
    return out
end

function Mix.tape(plugin, id, list)
    for _i, m in ipairs(Mix.tapes(plugin, list)) do if m.id == id then return m end end
end

--- A new mixtape called `name`: its id.
function Mix.create(plugin, name)
    name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then name = _("Mixtape") end
    local list = own(plugin)
    local id
    local n = #list
    repeat
        n = n + 1
        id = "mix" .. n
        local taken = false
        for _i, m in ipairs(list) do if m.id == id then taken = true end end
    until not taken
    list[#list + 1] = { id = id, name = name, made = os.time(), refs = {} }
    plugin:save()
    return id
end

local function ownTape(plugin, id)
    for i, m in ipairs(own(plugin)) do if m.id == id then return m, i end end
end

--- Put a song on one of your mixtapes (once): true, or false when it was there or the mixtape isn't yours.
function Mix.add(plugin, id, ref)
    local m = ownTape(plugin, id)
    if not m or not Mix.refId(ref) then return false end
    m.refs = type(m.refs) == "table" and m.refs or {}
    for _i, r in ipairs(m.refs) do if Mix.refId(r) == Mix.refId(ref) then return false end end
    m.refs[#m.refs + 1] = { src = ref.src, key = ref.key }
    plugin:save()
    return true
end

function Mix.rename(plugin, id, name)
    local m = ownTape(plugin, id)
    name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if not m or name == "" then return false end
    m.name = name
    plugin:save()
    return true
end

--- Delete one of your mixtapes (the songs stay on the Kindle).
function Mix.delete(plugin, id)
    local m, i = ownTape(plugin, id)
    if not m then return false end
    table.remove(own(plugin), i)
    plugin:save()
    return true
end

--- A mixtape's songs, ready to play, in its order.
function Mix.tapeSongs(plugin, tape, list)
    list = list or Mix.albums(plugin)
    if tape.kind == "plex" then return Mix.songs(list, Mix.allRefs({ tape.c })) end
    return Mix.songs(list, tape.refs)
end

--- Move a mixtape's song at `from` to `to` (its places among the songs that are on the Kindle, as shown),
--- or take it off (`to` nil). Yours: its names; a Plex playlist: its copy here (Plex keeps its own order);
--- Favourites: only taking off. True when something changed.
function Mix.move(plugin, tape, from, to, list)
    local songs = Mix.tapeSongs(plugin, tape, list)
    local a = songs[from]
    if not a then return false end
    local a_id = a.src .. "/" .. a.ref_key
    if tape.kind == "favs" then
        if to then return false end
        favs(plugin)[a_id] = nil
        plugin:save()
        return true
    end
    local b = to and songs[to] or nil
    if to and (not b or to == from) then return false end
    local seq, id_of
    if tape.kind == "plex" then
        seq = tape.c.tracks
        id_of = function(t) return sub(tape.c) .. "/" .. tostring(t.key or t.base or t.file) end
    else
        local m = ownTape(plugin, tape.id)
        if not m then return false end
        seq, id_of = m.refs, Mix.refId
    end
    local fi, ti
    for i, x in ipairs(seq) do
        if id_of(x) == a_id then fi = i end
        if b and id_of(x) == b.src .. "/" .. b.ref_key then ti = i end
    end
    if not fi or (to and not ti) then return false end
    local x = table.remove(seq, fi)
    if to then table.insert(seq, ti, x) end
    if tape.kind == "plex" then Music().save(tape.c) else plugin:save() end
    return true
end

--- "20 songs · 1 h 04".
function Mix.lengthText(songs)
    local ms = 0
    for _i, t in ipairs(songs or {}) do ms = ms + (tonumber(t.duration) or 0) end
    local m = math.floor(ms / 60000 + 0.5)
    local n = #(songs or {})
    local count = n == 1 and _("1 song") or T(_("%1 songs"), n)
    if m < 1 then return count end
    if m < 60 then return T(_("%1 · %2 min"), count, m) end
    return T(_("%1 · %2 h %3"), count, math.floor(m / 60), string.format("%02d", m % 60))
end

--- What the music player plays for a list of songs: a collection in the music folder.
function Mix.collection(plugin, kind, key, title, songs)
    return { kind = kind, key = key, title = title, tracks = songs, dir = Music().root(plugin) }
end

--- Play a mixtape from its song `start`. The player, or nil with nothing to play.
function Mix.play(plugin, tape, start, list)
    local songs = Mix.tapeSongs(plugin, tape, list)
    if #songs == 0 then return nil end
    local c = Mix.collection(plugin, "mixtape", tape.id, tape.name, songs)
    local p = Music().Player:new(plugin, c, math.max(1, math.min(#songs, start or 1)), false)
    return p:play() and p or nil
end

---------------------------------------------------------------- radio

--- A decade's name: 1994 → 1990, "The nineties".
function Mix.decade(year)
    year = tonumber(year)
    if not year or year < 1900 or year > 2999 then return nil end
    local d = math.floor(year / 10) * 10
    local names = { [0] = _("The noughties"), [10] = _("The tens"), [20] = _("The twenties"), [30] = _("The thirties"), [40] = _("The forties"),
        [50] = _("The fifties"), [60] = _("The sixties"), [70] = _("The seventies"), [80] = _("The eighties"), [90] = _("The nineties") }
    local name = names[d % 100]
    -- (a century that isn't the usual one for the name: say the year)
    if (d >= 2000 and d % 100 >= 30) or (d < 2000 and d % 100 < 30) then name = T(_("The %1s"), d) end
    return d, name
end

--- A station's place on the dial, `i` of `n`: odd tenths between 88.1 and 107.9, spread out (pure).
function Mix.freq(i, n)
    local steps = math.floor((Mix.DIAL_TO - Mix.DIAL_FROM) / 0.2 + 0.5) -- 99
    local gap = math.max(1, math.min(10, math.floor(steps / math.max(1, n))))
    return math.floor((Mix.DIAL_FROM + ((i - 1) * gap % (steps + 1)) * 0.2) * 10 + 0.5) / 10
end

--- The stations: { id, name, about, refs, freq }, in dial order. Only ones with songs.
function Mix.stations(plugin, list)
    list = list or Mix.albums(plugin)
    local out = {}
    local function add(id, name, about, refs)
        if #refs > 0 then out[#out + 1] = { id = id, name = name, about = about, refs = refs } end
    end
    add("all", _("Everything"), _("every song on this Kindle"), Mix.allRefs(list))
    local fresh = {}
    for i, c in ipairs(Mix.sorted(list, "added")) do if i <= 3 then fresh[#fresh + 1] = c end end
    if #list > 3 then add("fresh", _("Fresh in"), _("the newest albums here"), Mix.allRefs(fresh)) end
    add(Mix.FAVS, _("Favourites"), _("the songs you hearted"), Mix.favRefs(plugin))
    local decades, order = {}, {}
    for _i, c in ipairs(list) do
        local d, name = Mix.decade(c.year)
        if d and c.kind == "album" then
            if not decades[d] then decades[d] = { name = name, cs = {} }; order[#order + 1] = d end
            table.insert(decades[d].cs, c)
        end
    end
    table.sort(order)
    if #order > 1 then
        for _i, d in ipairs(order) do add("d" .. d, decades[d].name, T(_("albums from the %1s"), d), Mix.allRefs(decades[d].cs)) end
    end
    for _i, m in ipairs(Mix.tapes(plugin, list)) do
        if m.kind ~= "favs" then
            add("tape:" .. m.id, m.name, _("a mixtape, shuffled"), m.kind == "plex" and Mix.allRefs({ m.c }) or m.refs)
        end
    end
    for i, s in ipairs(out) do s.freq = Mix.freq(i, #out) end
    return out
end

--- A number from a string, the same every time (for the day's order).
local function seedOf(str)
    local h = 5381
    for i = 1, #str do h = (h * 33 + str:byte(i)) % 2147483647 end
    return h
end

--- `n` places in the order of the day for `seed` (pure: its own generator, not math.random).
function Mix.dayOrder(n, seed)
    local order = {}
    for i = 1, n do order[i] = i end
    local x = seed % 2147483647
    if x <= 0 then x = 1 end
    for i = n, 2, -1 do
        x = (x * 48271) % 2147483647
        local j = x % i + 1
        order[i], order[j] = order[j], order[i]
    end
    return order
end

--- What's on air at `now` on a station whose songs last `durations` (ms each, in the station's order of
--- the day): which one, and how far into it (ms). The day's programme goes round from midnight (pure).
function Mix.onAir(durations, now)
    local total = 0
    for _i, d in ipairs(durations) do total = total + math.max(1000, tonumber(d) or 180000) end
    if total <= 0 then return 1, 0 end
    local t = os.date("*t", now or os.time())
    local at = ((t.hour * 3600 + t.min * 60 + t.sec) * 1000) % total
    for i, d in ipairs(durations) do
        d = math.max(1000, tonumber(d) or 180000)
        if at < d then return i, at end
        at = at - d
    end
    return 1, 0
end

--- A station's songs in its order for the day of `now`.
function Mix.programme(station, list, now)
    local songs = Mix.songs(list, station.refs)
    local t = os.date("*t", now or os.time())
    local order = Mix.dayOrder(#songs, seedOf(station.id .. "|" .. t.year .. "-" .. t.yday))
    local out = {}
    for i, k in ipairs(order) do out[i] = songs[k] end
    return out
end

--- Tune to a station: it plays from what's on air now, without end. The player, or nil.
function Mix.tune(plugin, station, list, now)
    list = list or Mix.albums(plugin)
    local songs = Mix.programme(station, list, now)
    if #songs == 0 then return nil end
    local durations = {}
    for i, t in ipairs(songs) do durations[i] = t.duration end
    local at, into = Mix.onAir(durations, now)
    local c = Mix.collection(plugin, "radio", station.id, station.name, songs)
    c.station = { id = station.id, name = station.name, freq = station.freq, about = station.about }
    local p = Music().Player:new(plugin, c, at, false)
    p["repeat"] = "all"
    -- (a song with no known length: from its start)
    p.pos = (tonumber(songs[at].duration) or 0) > 0 and math.min(into, songs[at].duration - 1000) or 0
    if p.pos < 0 then p.pos = 0 end
    return p:play() and p or nil
end

--- The station that plays, when one does: its { id, name, freq, about }.
function Mix.tuned()
    local p = Music().current
    return p and p.c and p.c.kind == "radio" and p.c.station or nil
end

--- "94.5".
function Mix.freqText(f) return string.format("%.1f", tonumber(f) or 0) end

return Mix
