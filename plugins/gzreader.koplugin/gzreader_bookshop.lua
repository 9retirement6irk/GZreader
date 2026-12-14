--[[--
The Catalog tab's Books page as a bookshop (the Bookshelf view,
common/gz_view.lua; the other views keep the list):

- a search slip pinned to the wall;
- two display ledges with covers face out: Continue reading (a ribbon and
  how far you are) and Recently added (a "new" tag), each ending in a tied
  bundle of spines that opens the whole list;
- a bookcase bay below, a compartment each for All books, Libraries,
  Shelves, Authors, Series and On this Kindle (Audiobooks have their own
  page since 1.27.x), each with a card clipped to it: its name, how many,
  its letter. What stands in it says what it is: spines, spines between
  bookends, a book face out, letter dividers, piles lying flat, tapes.

The page draws the browser's own root items (gzreader_browser.lua,
rootItems: each has a gz_id), so a letter opens what it opened in the list
(the Menu's shortcuts: Q search, W Continue reading, E Recently added, R All
books, T Libraries, Y Shelves, U Authors, I Series, O On this Kindle). The 5-way moves between the slip, the covers and the
compartments; Press or a tap opens. Covers come from gzreader_covers.lua;
the two lists are Grimmory's (kept like the list views keep them,
gzreader_listcache.lua) and fetched again each time the tab opens.

Counts come from what GZreader already keeps (the library index, the saved
lists): nothing is fetched for them. Magic shelves are only counted; their
rules are never shown.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen = Device.screen
local function S(px) return Screen:scaleBySize(px) end

local Shop = {
    COLS = 5,            -- a ledge: four covers and the bundle
    SHOWN = 4,           -- covers on a ledge
    LIST_LIMIT = 30,     -- what Grimmory is asked for (as the list views)
}

local function Shelf() return require("modules/filebrowser/patches/home/widgets/shelf") end

local function hand(size)
    local ok, Sticky = pcall(require, "gzreader_sticky")
    if ok and Sticky.hand then return Sticky.hand(size) end
    return Font:getFace("cfont", size)
end

local function hash(s)
    local h = 5381
    s = tostring(s or "")
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 2147483647 end
    return h
end

---------------------------------------------------------------- when

--- The Bookshelf view?
function Shop.bookshelf()
    local ok, on = pcall(function() return require("common/gz_view").isBookshelf() end)
    return ok and on == true
end

--- A Catalog page's root (Books, Audiobooks, Music: marked gz_root) in the
--- bookshelf view?
function Shop.applies(m)
    if type(m) ~= "table" or type(m.item_table) ~= "table" or not m.item_table.gz_root then return false end
    return Shop.bookshelf()
end

---------------------------------------------------------------- where things go

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

--- Where everything goes in a w x h page (px; s = the screen's scale
--- function). Pure: tested in run_tests.lua.
function Shop.layout(w, h, s)
    s = s or S
    local L = { w = w, h = h }
    local pad = s(12)
    L.slip = { x = pad, y = s(6), w = w - 2 * pad, h = s(30) }
    local cell_h = clamp(math.floor(h * 0.12), s(60), s(100))
    local top_b, side_b, gap = s(8), s(3), s(7)
    local case_h = top_b + 3 * cell_h + side_b
    L.case = { x = s(10), y = h - case_h - s(2), w = w - 2 * s(10), h = case_h, top = top_b, side = side_b, gap = gap }
    -- the two ledges share what's left
    local sign_h, ledge_h = s(24), s(10)
    local y = L.slip.y + L.slip.h + s(8)
    local fixed = sign_h + s(6) + ledge_h + s(8)
    local cover_h = math.floor((L.case.y - s(4) - y - 2 * fixed) / 2)
    local cgap = s(12)
    local col_w = math.floor((w - 2 * pad - (Shop.COLS - 1) * cgap) / Shop.COLS)
    local extra = s(6) + s(5) -- the pages and shadow behind a cover (shelf.lua paintBook: PAGES + 5)
    local box_w = col_w - extra
    local box_h = math.min(cover_h - extra, math.floor(box_w * 1.6))
    L.ledges = {}
    for i = 1, 2 do
        local sign = { x = pad, y = y, h = sign_h }
        local area_top = y + sign_h + s(6)
        local ledge = { x = s(8), y = area_top + cover_h, w = w - 2 * s(8), h = ledge_h }
        local cols = {}
        for c = 1, Shop.COLS do
            cols[c] = { x = pad + (c - 1) * (col_w + cgap), w = col_w }
        end
        L.ledges[i] = { sign = sign, top = area_top, cover_h = cover_h, box_w = box_w, box_h = box_h, cols = cols, ledge = ledge }
        y = ledge.y + ledge_h + s(8)
    end
    -- too short a page (landscape on a small screen): the list instead
    L.fits = box_h >= s(40) and box_w >= s(30)
    -- the compartments: two columns, three rows
    local inner_x = L.case.x + side_b
    local inner_w = L.case.w - 2 * side_b
    local cell_w = math.floor((inner_w - gap) / 2)
    L.cells = {}
    for r = 1, 3 do
        for c = 1, 2 do
            L.cells[#L.cells + 1] = {
                x = inner_x + (c - 1) * (cell_w + gap), y = L.case.y + top_b + (r - 1) * cell_h,
                w = cell_w, h = cell_h,
            }
        end
    end
    L.cell_h = cell_h
    return L
end

---------------------------------------------------------------- what goes where

--- The compartments, in order: { id, kind } (the kind says what stands in
--- it). Audiobooks have their own page of the Catalog tab (gzreader_catalog.lua)
--- since 1.27.x. The last one is Genres; not signed in, the server's card in its
--- place (the ways to sign in). The account and Reading stats are in Settings →
--- Accounts and services → Books. What's on the Kindle is in the Downloads tab.
function Shop.compartments(signed_out)
    return {
        { id = "all", kind = "spines" },
        { id = "libraries", kind = "bookends" },
        { id = "shelves", kind = "faceout" },
        { id = "authors", kind = "dividers" },
        { id = "series", kind = "piles" },
        signed_out and { id = "grimmory", kind = "account" } or { id = "genres", kind = "genres" },
    }
end

--- Each Catalog page drawn as a shop: its two ledges ({ id: the root
--- item that opens the whole list, label, empty, kind: "continue" (a ribbon
--- and how far) or "recent" (a NEW tag) }) and its compartments.
function Shop.pageSpec(section, signed_out)
    if section == "audiobooks" then
        return {
            search = _("Search audiobooks…"),
            ledges = {
                { id = "ab_continue", key = "ab_continue", kind = "continue", label = _("Continue listening"), empty = _("Nothing in progress yet") },
                { id = "ab_recent", key = "ab_recent", kind = "recent", label = _("Recently added"), empty = _("No audiobooks yet") },
            },
            compartments = {
                { id = "ab_all", kind = "tapes" },
                { id = "ab_authors", kind = "dividers" },
                { id = "ab_shelves", kind = "faceout" },
                { id = "ab_series", kind = "piles" },
                -- (Genres; not signed in, the server's card: the ways to sign in. Audiobooks
                -- from Plex: Plex's card, gzreader_plexaudio.lua)
                { id = "ab_genres", kind = "genres" },
                { id = "ab_account", kind = "account" },
            },
            cover_kind = "audiobook",
        }
    elseif section == "music" then
        return {
            search = _("Search artists, albums, tracks…"),
            music = true, -- (the ledges hold CD cases)
            ledges = {
                { id = "mu_played", key = "mu_played", kind = "played", label = _("Recently played"), empty = _("Nothing played yet") },
                { id = "mu_recent", key = "mu_recent", kind = "recent", label = _("Recently added"), empty = _("Nothing new yet") },
            },
            compartments = {
                { id = "mu_playlists", kind = "cds" },
                { id = "mu_albums", kind = "cds" },
                { id = "mu_artists", kind = "dividers" },
                { id = "mu_now", kind = "cds" },
                { id = "mu_account", kind = "account" },
            },
        }
    end
    return {
        search = _("Search titles, authors, series…"),
        ledges = {
            { id = "continue", key = "continue", kind = "continue", label = _("Continue reading"), empty = _("Nothing in progress yet") },
            { id = "recent", key = "recent", kind = "recent", label = _("Recently added"), empty = _("Nothing new yet") },
        },
        compartments = Shop.compartments(signed_out),
    }
end

--- Which compartment goes in each of the bookcase's `cells`: the Books
--- page (or a page not signed in: `fixed`) each where it goes, the other
--- pages the ones there now (`here(id)`) together, cobwebs ({ kind =
--- "empty" }) after; the account card (Grimmory's or Plex's) always in the
--- last cell, bottom right. Pure.
function Shop.arrange(compartments, here, fixed, cells)
    local out, account = {}, nil
    for _i, comp in ipairs(compartments) do
        if comp.kind == "account" then
            if fixed or (comp.id and here(comp.id)) then account = comp end
        elseif fixed or (comp.id and here(comp.id)) then
            out[#out + 1] = comp
        end
    end
    while #out < cells - (account and 1 or 0) do out[#out + 1] = { kind = "empty" } end
    if account then out[#out + 1] = account end
    return out
end

local function thousands(n)
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end
Shop.thousands = thousands

local function countOf(map)
    local n = 0
    for _k, _v in pairs(type(map) == "table" and map or {}) do n = n + 1 end
    return n
end

--- What a compartment's card says under its name. `known`: what GZreader
--- keeps (index = the library index, libraries / shelves / audiobooks = the
--- saved lists). Pure.
function Shop.cardText(id, known)
    known = known or {}
    local idx = known.index
    if id == "all" then
        return idx and tonumber(idx.total) and T(_("%1 books"), thousands(idx.total)) or _("A–Z")
    elseif id == "libraries" then
        local counts = idx and idx.libraries or nil
        local names, n = {}, 0
        for _i, lib in ipairs(type(known.libraries) == "table" and known.libraries or {}) do
            if type(lib) == "table" and lib.id and tostring(lib.id) ~= known.magazines
                    and (not counts or (tonumber(counts[tostring(lib.id)]) or 0) > 0) then
                n = n + 1
                if type(lib.name) == "string" then names[#names + 1] = lib.name end
            end
        end
        if n == 0 and counts then
            for _k, c in pairs(counts) do if (tonumber(c) or 0) > 0 then n = n + 1 end end
        end
        if n == 0 then return _("by library") end
        table.sort(names, function(a, b) return a:lower() < b:lower() end)
        local list = names[1] and (names[1] .. (names[2] and (", " .. names[2]) or "") .. (names[3] and "…" or "")) or nil
        return list and (tostring(n) .. " · " .. list) or (n == 1 and _("1 library") or T(_("%1 libraries"), n))
    elseif id == "shelves" then
        local n, magic = 0, 0
        for _i, sh in ipairs(type(known.shelves) == "table" and known.shelves or {}) do
            if type(sh) == "table" and sh.id then
                n = n + 1
                if sh.magic then magic = magic + 1 end
            end
        end
        if n == 0 then return _("yours and magic") end
        if magic > 0 then return T(_("%1 · %2 magic"), n, magic) end
        return n == 1 and _("1 shelf") or T(_("%1 shelves"), n)
    elseif id == "authors" then
        local n = idx and countOf(idx.authors) or 0
        return n > 0 and T(_("%1 · A–Z"), thousands(n)) or _("A–Z")
    elseif id == "series" then
        -- (series of two books or more: the list doesn't show the others)
        local n = 0
        for _k, sr in pairs(idx and idx.series or {}) do
            if type(sr) ~= "table" or (tonumber(sr.count) or 0) >= 2 then n = n + 1 end
        end
        return n > 0 and (n == 1 and _("1 series") or T(_("%1 series"), thousands(n))) or _("in order")
    elseif id == "genres" then
        local n = idx and countOf(idx.genres) or 0
        return n > 0 and (n == 1 and _("1 genre") or T(_("%1 genres"), thousands(n))) or _("by genre")
    elseif id == "audiobooks" then
        local n = tonumber(known.audiobooks)
        return n and n > 0 and (n == 1 and _("1 audiobook") or T(_("%1 audiobooks"), thousands(n))) or _("M4B and MP3")
    end
    return ""
end

--- The books a ledge shows: readable ones (as the list views), in order.
function Shop.ledgeBooks(list, readable)
    local out = {}
    for _i, b in ipairs(type(list) == "table" and list or {}) do
        -- (a book's id, or a Plex album's key on the Music page)
        if type(b) == "table" and (b.id or b.key) and (not readable or readable(b)) then out[#out + 1] = b end
    end
    return out
end

--- The bundle's tag: "+N more", or "See all" when they're all on the ledge.
function Shop.moreText(total)
    local more = (tonumber(total) or 0) - Shop.SHOWN
    return more > 0 and T(_("+%1 more"), more) or _("See all")
end

---------------------------------------------------------------- the lists (cached, fetched)

local function cacheKey(browser, what)
    local store = browser.plugin.store or {}
    return tostring(store.server) .. "|" .. tostring(store.username) .. "|" .. what
end

Shop.cacheKey = cacheKey

local ENDPOINT = { continue = "continue-reading", recent = "recently-added" }

--- Not signed in to Grimmory: its pages' shelves stay empty (nothing
--- saved from an account before is shown).
local function signedOut(browser)
    return not require("gzreader_browser").signedIn(browser)
end
Shop.signedOut = signedOut

--- The two ledges' books now (saved copies), and a fresh fetch once per
--- visit; the page is drawn again when it's back.
function Shop.lists(browser, section)
    if section == "audiobooks" then return Shop.audioLists(browser) end
    if section == "music" then return Shop.musicLists(browser) end
    if signedOut(browser) then return { fetched = true } end
    local st = browser._shop or {}
    browser._shop = st
    local Cache = require("gzreader_listcache")
    for id, ep in pairs(ENDPOINT) do
        if st[id] == nil then st[id] = Cache.get(cacheKey(browser, "simple:" .. ep)) end
    end
    if not st.asked then
        st.asked = true
        Shop.fetch(browser)
    end
    return st
end

--- The Music page's two ledges: Recently played (played on this Kindle,
--- then on Plex's own players) and Recently added, from Plex, saved like
--- the other pages' lists (Plex items: { type, key, title, artist, thumb … }).
function Shop.musicLists(browser)
    local st = browser._shop_music or {}
    browser._shop_music = st
    local Cache = require("gzreader_listcache")
    for _i, id in ipairs({ "mu_played", "mu_recent" }) do
        if st[id .. "_remote"] == nil then st[id .. "_remote"] = Cache.get(cacheKey(browser, "shop:" .. id)) end
    end
    local store = browser.plugin and browser.plugin.store or {}
    local seen, played = {}, {}
    for _i, src in ipairs({ type(store.music_recent) == "table" and store.music_recent or {},
            type(st.mu_played_remote) == "table" and st.mu_played_remote or {} }) do
        for _j, it in ipairs(src) do
            if type(it) == "table" and it.key and not seen[tostring(it.key)] then
                seen[tostring(it.key)] = true
                played[#played + 1] = it
            end
        end
    end
    st.mu_played = played
    st.mu_recent = st.mu_recent_remote
    -- (asked once a visit; not yet signed in or no Wi-Fi: asked again next time)
    if not st.asked then st.asked = Shop.fetchMusic(browser) == true end
    return st
end

--- Another music library chosen (gzreader_musictab.lua): the Music page's
--- shelves are the old one's; empty them and ask Plex again.
function Shop.forgetMusic(plugin)
    local Cache = require("gzreader_listcache")
    for _i, id in ipairs({ "mu_played", "mu_recent" }) do Cache.put(cacheKey({ plugin = plugin }, "shop:" .. id), {}) end
    local B = package.loaded["gzreader_browser"]
    local cur = type(B) == "table" and B.current
    if type(cur) == "table" then cur._shop_music = nil end
end

function Shop.fetchMusic(browser)
    local st = browser._shop_music
    local Music = require("gzreader_music")
    local plex = Music.plex(browser.plugin)
    if not plex:isConnected() then return false end
    local function go()
        st.loading = true
        require("gzreader_async").run(nil, function()
            local sec = plex:musicSection()
            local key = type(sec) == "table" and sec.key
            if not key then return {} end
            return { mu_played = plex:recentAlbums(key, "played", Shop.LIST_LIMIT), mu_recent = plex:recentAlbums(key, "added", Shop.LIST_LIMIT) }
        end, function(res)
            st.loading = false
            if type(res) == "table" then
                local Cache = require("gzreader_listcache")
                for _i, id in ipairs({ "mu_played", "mu_recent" }) do
                    if type(res[id]) == "table" then
                        st[id .. "_remote"] = res[id]
                        Cache.put(cacheKey(browser, "shop:" .. id), res[id])
                    end
                end
            end
            st.fetched = true
            local m = browser.menu
            if m and not browser.closed and Shop.applies(m) and m.item_table.gz_catalog == "music" then pcall(m.updateItems, m) end
        end, "music shelves")
    end
    local Net = require("gzreader_net")
    if Net.connected() then go() else Net.run(go, { quiet = true, reason = "Catalog: music" }) end
    return true
end

--- The audiobooks on the Kindle you've listened to, newest first, as
--- book-like tables (store.audiobooks: pos_ms, updated): Continue listening's
--- first ones.
function Shop.listening(plugin)
    local out = {}
    local ok, Audiobook = pcall(require, "gzreader_audiobook")
    for id, e in pairs(type(plugin.store) == "table" and type(plugin.store.audiobooks) == "table" and plugin.store.audiobooks or {}) do
        if type(e) == "table" and (tonumber(e.pos_ms) or 0) > 0 then
            local data = ok and Audiobook.load(plugin, id)
            local okt, total = false, nil
            if data and Audiobook.total then okt, total = pcall(Audiobook.total, data) end
            total = okt and tonumber(total) or nil
            local pct = total and total > 0 and math.min(100, e.pos_ms * 100 / total) or nil
            if data and (not pct or pct < 99.5) then
                out[#out + 1] = { id = id, title = e.title or data.title, authors = (e.author or data.author) and { e.author or data.author } or nil,
                    primaryFileType = "AUDIOBOOK", readProgress = pct, _updated = tonumber(e.updated) or 0 }
            end
        end
    end
    table.sort(out, function(a, b) return a._updated > b._updated end)
    return out
end

--- The Audiobooks page's two ledges: Continue listening (the Kindle's, then
--- Grimmory's in progress) and Recently added, saved like the Books page's.
function Shop.audioLists(browser)
    local plex_sec = require("gzreader_plexaudio").section(browser.plugin)
    if plex_sec then return Shop.plexAudioLists(browser, plex_sec) end
    if signedOut(browser) then return { fetched = true } end
    local st = browser._shop_audio or {}
    if st.plex then st = {} end -- (Plex's lists were showing)
    browser._shop_audio = st
    local Cache = require("gzreader_listcache")
    for _i, id in ipairs({ "ab_continue", "ab_recent" }) do
        if st[id .. "_remote"] == nil then st[id .. "_remote"] = Cache.get(cacheKey(browser, "shop:" .. id)) end
    end
    local seen, cont = {}, {}
    for _i, src in ipairs({ Shop.listening(browser.plugin), type(st.ab_continue_remote) == "table" and st.ab_continue_remote or {} }) do
        for _j, b in ipairs(src) do
            if type(b) == "table" and b.id ~= nil and not seen[tostring(b.id)] then
                seen[tostring(b.id)] = true
                cont[#cont + 1] = b
            end
        end
    end
    st.ab_continue = cont
    st.ab_recent = st.ab_recent_remote
    if not st.asked then
        st.asked = true
        Shop.fetchAudio(browser)
    end
    return st
end

--- The Audiobooks page's shelves with audiobooks from a Plex library:
--- Continue listening (what you've listened to on the Kindle, then the
--- library's albums played last, by any Plex player) and Recently added.
function Shop.plexAudioLists(browser, sec)
    local st = browser._shop_audio or {}
    if st.plex ~= sec.key then st = { plex = sec.key } end
    browser._shop_audio = st
    local Cache = require("gzreader_listcache")
    local PA = require("gzreader_plexaudio")
    for _i, id in ipairs({ "ab_continue", "ab_recent" }) do
        if st[id .. "_remote"] == nil then st[id .. "_remote"] = Cache.get(cacheKey(browser, "shop:p" .. id .. ":" .. tostring(sec.key))) end
    end
    local seen, cont = {}, {}
    for _i, src in ipairs({ Shop.listening(browser.plugin), PA.books(st.ab_continue_remote) }) do
        for _j, b in ipairs(src) do
            if type(b) == "table" and b.id ~= nil and not seen[tostring(b.id)] then
                seen[tostring(b.id)] = true
                cont[#cont + 1] = b
            end
        end
    end
    st.ab_continue = cont
    st.ab_recent = PA.books(st.ab_recent_remote)
    if not st.asked then
        st.asked = true
        Shop.fetchPlexAudio(browser, sec)
    end
    return st
end

function Shop.fetchPlexAudio(browser, sec)
    local st = browser._shop_audio
    local plex = require("gzreader_music").plex(browser.plugin)
    if not plex:isConnected() then return end
    local Net = require("gzreader_net")
    local function go()
        st.loading = true
        require("gzreader_async").run(nil, function()
            return { ab_continue = plex:recentAlbums(sec.key, "played", Shop.LIST_LIMIT), ab_recent = plex:recentAlbums(sec.key, "added", Shop.LIST_LIMIT) }
        end, function(res)
            st.loading = false
            if type(res) == "table" then
                local Cache = require("gzreader_listcache")
                for _i, id in ipairs({ "ab_continue", "ab_recent" }) do
                    if type(res[id]) == "table" then
                        st[id .. "_remote"] = res[id]
                        Cache.put(cacheKey(browser, "shop:p" .. id .. ":" .. tostring(sec.key)), res[id])
                    end
                end
            end
            st.fetched = true
            local m = browser.menu
            if m and not browser.closed and Shop.applies(m) and m.item_table.gz_catalog == "audiobooks" then pcall(m.updateItems, m) end
        end, "plex audiobook shelves")
    end
    if Net.connected() then return go() end
    Net.run(go, { quiet = true, reason = "Catalog: audiobooks" })
end

function Shop.fetchAudio(browser)
    local st = browser._shop_audio
    if not (browser.api and browser.api.isPaired and browser.api:isPaired()) then return end
    local Net = require("gzreader_net")
    local function go()
        st.loading = true
        local api = browser.api
        local audio = { "AUDIOBOOK" }
        require("gzreader_async").run(api, function()
            local cont = api:listBooks{ page = 0, size = Shop.LIST_LIMIT, status = api.IN_PROGRESS or require("gzreader_api").IN_PROGRESS,
                sort = "lastReadTime", dir = "desc", fileType = audio }
            local recent = api:listBooks{ page = 0, size = Shop.LIST_LIMIT, sort = "addedOn", dir = "desc", fileType = audio }
            return { ab_continue = type(cont) == "table" and cont.content or nil, ab_recent = type(recent) == "table" and recent.content or nil,
                total = type(recent) == "table" and tonumber(recent.totalElements) or nil }
        end, function(res)
            st.loading = false
            if type(res) == "table" then
                local Cache = require("gzreader_listcache")
                -- (how many audiobooks there are, from the server: All audiobooks' count)
                if res.total and res.total > 0 then
                    Cache.put(require("gzreader_browser").savedKey(browser, "audio-count"), { total = res.total })
                end
                for _i, id in ipairs({ "ab_continue", "ab_recent" }) do
                    if type(res[id]) == "table" then
                        st[id .. "_remote"] = res[id]
                        Cache.put(cacheKey(browser, "shop:" .. id), res[id])
                    end
                end
            end
            st.fetched = true
            local m = browser.menu
            if m and not browser.closed and Shop.applies(m) and m.item_table.gz_catalog == "audiobooks" then pcall(m.updateItems, m) end
        end, "audiobook shelves")
    end
    if Net.connected() then return go() end
    Net.run(go, { quiet = true, reason = "Catalog: audiobooks", usb = true })
end

function Shop.fetch(browser)
    local st = browser._shop
    if not (browser.api and browser.api.isPaired and browser.api:isPaired()) then return end
    local Net = require("gzreader_net")
    local function go()
        st.loading = true
        local api = browser.api
        local hide = require("gzreader_magazines").hider(browser.plugin)
        require("gzreader_async").run(api, function()
            -- (with a magazine library: Recently added without the new issues, gzreader_magazines.lua)
            return { continue = api:continueReading(Shop.LIST_LIMIT),
                recent = hide and require("gzreader_magazines").recent(api, hide, Shop.LIST_LIMIT)
                    or api:simpleList(ENDPOINT.recent, Shop.LIST_LIMIT) }
        end, function(res)
            st.loading = false
            if type(res) == "table" then
                local Cache = require("gzreader_listcache")
                for id, ep in pairs(ENDPOINT) do
                    if type(res[id]) == "table" then
                        st[id] = res[id]
                        Cache.put(cacheKey(browser, "simple:" .. ep), res[id])
                    end
                end
            end
            st.fetched = true
            local m = browser.menu
            if m and not browser.closed and Shop.applies(m) and (m.item_table.gz_catalog or "books") == "books" then pcall(m.updateItems, m) end
        end, "bookshop")
    end
    if Net.connected() then return go() end
    Net.run(go, { quiet = true, reason = "Grimmory tab", usb = true })
end

--- What the cards count (nothing fetched: what GZreader keeps).
function Shop.known(browser)
    -- (kept a minute: it read three saved lists and checked every downloaded
    -- file each time the front page was drawn, on every return to it)
    local st = browser._shop or {}
    browser._shop = st
    if st.known and os.time() - (st.known_at or 0) < Shop.KNOWN_SECONDS then return st.known end
    local known = Shop.readKnown(browser)
    st.known, st.known_at = known, os.time()
    return known
end
Shop.KNOWN_SECONDS = 60

function Shop.readKnown(browser)
    local Cache = require("gzreader_listcache")
    local known = {}
    pcall(function() known.index = require("gzreader_index").load(browser.plugin.store) end)
    known.libraries = Cache.get(cacheKey(browser, "libraries"))
    known.magazines = require("gzreader_magazines").key(browser.plugin.store) -- (its own page: not among Libraries)
    known.shelves = Cache.get(cacheKey(browser, "shelves"))
    local ab = Cache.get(cacheKey(browser, "audiobooks"))
    known.audiobooks = type(ab) == "table" and tonumber(ab.totalElements) or nil
    return known
end

---------------------------------------------------------------- something you can pick

local Hot = InputContainer:extend{ menu = nil, entry = nil, rect = nil }

function Hot:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = 0, h = 0 }
    local range = function() return self.dimen end
    self.ges_events = {
        TapShop = { GestureRange:new{ ges = "tap", range = range } },
        HoldShop = { GestureRange:new{ ges = "hold", range = range } },
    }
end

function Hot:getSize() return Geom:new{ w = self.dimen.w, h = self.dimen.h } end
function Hot:paintTo() end -- (the page paints it)

function Hot:onTapShop()
    if not self.entry then return true end
    local menu, entry = self.menu, self.entry
    UIManager:nextTick(function() menu:onMenuSelect(entry) end)
    return true
end

function Hot:onHoldShop()
    if self.entry and self.menu.onMenuHold then self.menu:onMenuHold(self.entry) end
    return true
end

local function redraw(menu, shop)
    UIManager:setDirty(menu.show_parent, function()
        return "ui", shop and shop.dimen or menu.dimen
    end)
end

function Hot:onFocus() self.focused = true; redraw(self.menu, self.shop); return true end
function Hot:onUnfocus() self.focused = false; redraw(self.menu, self.shop); return true end

---------------------------------------------------------------- painting bits

local function gray(v) return Blitbuffer.gray(math.max(0, math.min(1, v))) end

--- A rectangle `darkness` (0 white … 1 black) of grey, or of the shelves'
--- wood on a colour screen (gzreader_shelftheme.lua Theme.wood).
local function wood(bb, x, y, w, h, darkness)
    local ok, Theme = pcall(require, "gzreader_shelftheme")
    local colour = ok and Theme.wood and Theme.wood() or nil
    if colour and bb.paintRectRGB32 then
        local r, g, b = Theme.woodAt(colour, math.floor((1 - math.max(0, math.min(1, darkness))) * 255 + 0.5))
        bb:paintRectRGB32(x, y, w, h, Blitbuffer.ColorRGB32(r, g, b, 0xFF))
    else
        bb:paintRect(x, y, w, h, gray(darkness))
    end
end
Shop.wood = wood

--- Book cloth for the bookcase's made-up books (spines, bundles, piles): on a
--- colour screen a colour picked by `seed`, as light or dark as the grey
--- `shade` it stands for; elsewhere that grey. Returns whether it's dark.
Shop.CLOTH = {
    dark = { { 122, 31, 43 }, { 31, 62, 105 }, { 36, 92, 66 }, { 84, 46, 102 }, { 22, 96, 104 }, { 118, 60, 38 }, { 44, 52, 92 }, { 58, 74, 40 } },
    light = { { 214, 168, 120 }, { 168, 196, 214 }, { 196, 214, 170 }, { 226, 196, 128 }, { 214, 170, 180 }, { 190, 180, 214 } },
}
local function cloth(bb, x, y, w, h, shade, seed)
    local ok, on = pcall(function() return require("gzreader_colour").enabled() end)
    if ok and on and bb.paintRectRGB32 then
        local list = shade >= 0.5 and Shop.CLOTH.dark or Shop.CLOTH.light
        local c = list[(hash(tostring(seed) .. "cloth") % #list) + 1]
        bb:paintRectRGB32(x, y, w, h, Blitbuffer.ColorRGB32(c[1], c[2], c[3], 0xFF))
    else
        bb:paintRect(x, y, w, h, gray(shade))
    end
    return shade >= 0.5
end
Shop.cloth = cloth

local function text(bb, str, face, x, y, opts)
    opts = opts or {}
    local TextWidget = require("ui/widget/textwidget")
    local tw = TextWidget:new{ text = str, face = face, bold = opts.bold, fgcolor = opts.color, max_width = opts.max_width }
    local sz = tw:getSize()
    if opts.center then x = x - math.floor(sz.w / 2) end
    if opts.middle then y = y - math.floor(sz.h / 2) end
    tw:paintTo(bb, x, y)
    tw:free()
    return sz
end

local function badge(bb, menu, letter, x, y, side)
    if not (letter and menu.is_enable_shortcut) then return 0 end
    side = side or S(20)
    local Menu = require("ui/widget/menu")
    local ok, icon = pcall(Menu.getItemShortCutIcon, nil, Geom:new{ w = side, h = side }, letter, "square")
    if not (ok and icon) then return 0 end
    bb:paintRect(x, y, side, side, Blitbuffer.COLOR_WHITE)
    icon:paintTo(bb, x, y)
    if icon.free then icon:free() end
    return side
end

local function focusRing(bb, r)
    local o = S(4)
    bb:paintBorder(r.x - o, r.y - o, r.w + 2 * o, r.h + 2 * o, math.max(2, S(3)), Blitbuffer.COLOR_BLACK)
end

--- A clip (bulldog clip seen from the front) centred at cx on y.
local function clip(bb, cx, y, w)
    local h = S(8)
    local x = cx - math.floor(w / 2)
    for i = 0, h - 1 do bb:paintRect(x, y - h + i + S(2), w, 1, gray(0.3 + 0.35 * i / h)) end
    bb:paintBorder(x, y - h + S(2), w, h, 1, gray(0.85))
end

--- The wall: white with faint boards.
local function paintWall(bb, x, y, w, h)
    bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
    local step = S(48)
    for sx = x + step, x + w - 1, step do bb:paintRect(sx, y, math.max(1, S(2)), h, gray(0.06)) end
end

local function paintSign(bb, menu, sign, label, count, letter)
    local face = hand(20)
    local TextWidget = require("ui/widget/textwidget")
    local t = TextWidget:new{ text = label, face = face, fgcolor = Blitbuffer.COLOR_WHITE }
    local c = count and TextWidget:new{ text = count, face = Font:getFace("cfont", 11), fgcolor = gray(0.2) } or nil
    local side = (letter and menu.is_enable_shortcut) and S(20) or 0
    local inner = S(8) + (side > 0 and side + S(8) or 0) + t:getSize().w + (c and (S(8) + c:getSize().w) or 0) + S(12)
    local x, y, h = sign.x, sign.y, sign.h
    bb:paintRect(x + S(3), y + S(3), inner, h, gray(0.25)) -- its shadow
    bb:paintRect(x, y, inner, h, gray(0.82))
    bb:paintBorder(x, y, inner, h, math.max(2, S(3)), gray(0.45))
    local cx = x + S(8)
    if side > 0 then badge(bb, menu, letter, cx, y + math.floor((h - side) / 2), side); cx = cx + side + S(8) end
    t:paintTo(bb, cx, y + math.floor((h - t:getSize().h) / 2))
    cx = cx + t:getSize().w + S(8)
    if c then c:paintTo(bb, cx, y + math.floor((h - c:getSize().h) / 2)); c:free() end
    t:free()
    return { x = x, y = y, w = inner, h = h }
end

local function paintLedge(bb, r)
    -- the theme's plank (gzreader_shelftheme.lua: oak, walnut), or flat greys
    local okt, Theme = pcall(require, "gzreader_shelftheme")
    local top_h = math.max(1, math.floor(r.h * 0.6))
    local plank = okt and r.h >= 4 and Theme.plank(r.w, top_h, r.h - top_h) or nil
    if plank then
        bb:blitFrom(plank, r.x, r.y, 0, 0, r.w, r.h)
    else
        -- (plain: flat greys, or painted wood on a colour screen)
        local colour = okt and Theme.wood and Theme.wood() or nil
        for i = 0, r.h - 1 do
            local d = 0.10 + 0.32 * i / r.h
            if colour and bb.paintRectRGB32 then
                local cr, cg, cb = Theme.woodAt(colour, math.floor((1 - d) * 255 + 0.5))
                bb:paintRectRGB32(r.x, r.y + i, r.w, 1, Blitbuffer.ColorRGB32(cr, cg, cb, 0xFF))
            else
                bb:paintRect(r.x, r.y + i, r.w, 1, gray(d))
            end
        end
    end
    bb:paintBorder(r.x, r.y, r.w, r.h, math.max(1, S(1)), gray(0.85))
    -- its shadow on the wall, and the covers' on its top
    for i = 0, S(4) - 1 do bb:darkenRect(r.x + S(4), r.y + r.h + i, r.w - S(8), 1, 0.35 * (1 - i / S(4))) end
end

--- A ribbon hanging from a cover's top edge at x (a notch at its end).
local function ribbon(bb, x, y, w, h, color)
    local notch = math.floor(w / 2)
    for i = 0, h - 1 do
        if i < h - notch then
            bb:paintRect(x, y + i, w, 1, color)
        else
            local k = i - (h - notch)
            bb:paintRect(x, y + i, notch - k, 1, color)
            bb:paintRect(x + w - (notch - k), y + i, notch - k, 1, color)
        end
    end
end

--- A cover-sized stand-in: a shade, the title and author.
local function standIn(book, w, h)
    local FrameContainer = require("ui/widget/container/framecontainer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local shades = { 0.75, 0.15, 0.45, 0.6 }
    local shade = shades[(hash(book.id) % #shades) + 1]
    local ink = shade >= 0.5 and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK
    local tw = w - S(12)
    local authors = type(book.authors) == "table" and table.concat(book.authors, ", ") or ""
    local group = VerticalGroup:new{ align = "center",
        TextBoxWidget:new{ text = book.title or "?", face = Font:getFace("cfont", 13), bold = true, width = tw,
            alignment = "center", fgcolor = ink, height = math.floor(h * 0.6), height_adjust = true, height_overflow_show_ellipsis = true },
        VerticalSpan:new{ width = S(4) },
        TextBoxWidget:new{ text = authors, face = Font:getFace("cfont", 10), width = tw, alignment = "center", fgcolor = ink,
            height = math.floor(h * 0.25), height_adjust = true, height_overflow_show_ellipsis = true },
    }
    return FrameContainer:new{ width = w, height = h, padding = 0, margin = 0, bordersize = 1,
        color = Blitbuffer.COLOR_BLACK, background = gray(shade),
        CenterContainer:new{ dimen = Geom:new{ w = w - 2, h = h - 2 }, group } }
end

--- A tied bundle of spines with a tag, in the column `col` standing on y.
local function paintBundle(bb, col, bottom, h, label, seed)
    local n, sw = 5, math.max(S(10), math.floor(col.w / 8))
    local total = n * sw + (n - 1)
    local x = col.x + math.floor((col.w - total) / 2)
    local shades = { 0.75, 0.15, 0.55, 0.3, 0.85, 0.45 }
    for k = 1, n do
        local sh = math.floor(h * (0.78 + ((hash(seed .. k) % 20) / 100)))
        local sx = x + (k - 1) * (sw + 1)
        cloth(bb, sx, bottom - sh, sw, sh, shades[(hash(seed .. k) % #shades) + 1], seed .. k)
        Shelf().shadeRound(bb, sx, bottom - sh, sw, sh, 0.8)
        bb:paintBorder(sx, bottom - sh, sw, sh, 1, gray(0.9))
    end
    -- the twine round them, and the tag on it
    local ty = bottom - math.floor(h * 0.45)
    bb:paintRect(x - S(2), ty, total + S(4), math.max(2, S(2)), Blitbuffer.COLOR_BLACK)
    local TextWidget = require("ui/widget/textwidget")
    local t = TextWidget:new{ text = label, face = hand(16), max_width = col.w + S(10) }
    local tsz = t:getSize()
    local tw, th = tsz.w + S(12), tsz.h + S(4)
    local tx, tyy = col.x + math.floor((col.w - tw) / 2), ty - math.floor(th / 2)
    bb:paintRect(tx + S(2), tyy + S(2), tw, th, gray(0.35))
    bb:paintRect(tx, tyy, tw, th, Blitbuffer.COLOR_WHITE)
    bb:paintBorder(tx, tyy, tw, th, math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
    t:paintTo(bb, tx + S(6), tyy + S(2))
    t:free()
    return { x = math.min(x, tx), y = bottom - h, w = math.max(total, tw), h = h }
end

---------------------------------------------------------------- the compartments' contents

local SPINE_SHADES = { 0.78, 0.12, 0.55, 0.3, 0.88, 0.45, 0.2, 0.65 }

local function spine(bb, x, bottom, w, h, seed)
    local shade = SPINE_SHADES[(hash(seed) % #SPINE_SHADES) + 1]
    cloth(bb, x, bottom - h, w, h, shade, seed)
    -- two bands near the top
    local band = shade >= 0.5 and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK
    bb:paintRect(x, bottom - h + S(6), w, 1, band)
    bb:paintRect(x, bottom - h + S(9), w, 1, band)
    Shelf().shadeRound(bb, x, bottom - h, w, h, 0.8)
    bb:paintBorder(x, bottom - h, w, h, 1, gray(0.9))
end

local function spines(bb, x, bottom, room_w, max_h, seed, count)
    local spans, k = {}, 0
    while true do
        k = k + 1
        local hv = hash(seed .. ":" .. k)
        local w = S(10) + hv % S(5)
        if (count and k > count) or x + w > room_w then break end
        local h = math.floor(max_h * (0.72 + (math.floor(hv / 7) % 26) / 100))
        spine(bb, x, bottom, w, h, seed .. k)
        spans[#spans + 1] = { x = x, w = w, h = h }
        x = x + w + 1
    end
    return x, spans
end

local function bookend(bb, x, bottom, h)
    local w = S(6)
    bb:paintRect(x, bottom - h, w, h, gray(0.6))
    bb:paintRect(x - S(3), bottom - S(3), w + S(6), S(3), gray(0.7))
    bb:paintBorder(x, bottom - h, w, h, 1, gray(0.9))
    return x + w + S(4)
end

local function divider(bb, x, bottom, h, letter)
    local w = S(22)
    bb:paintRect(x, bottom - h, w, h, Blitbuffer.COLOR_WHITE)
    bb:paintBorder(x, bottom - h, w, h, math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
    text(bb, letter, Font:getFace("cfont", 13), x + math.floor(w / 2), bottom - h + S(4), { bold = true, center = true })
    return x + w + S(3)
end

local function flatPile(bb, cx, bottom, n, seed)
    local y = bottom
    for k = 1, n do
        local hv = hash(seed .. "p" .. k)
        local w = S(36) + hv % S(14)
        local h = S(8)
        local x = cx - math.floor(w / 2) + (math.floor(hv / 11) % S(7)) - S(3)
        cloth(bb, x, y - h, w, h, SPINE_SHADES[(hv % #SPINE_SHADES) + 1], seed .. "p" .. k)
        bb:darkenRect(x, y - S(2), w, S(2), 0.3)
        bb:lightenRect(x, y - h, w, S(2), 0.3)
        bb:paintBorder(x, y - h, w, h, 1, gray(0.9))
        -- the pages' edge on the right
        bb:paintRect(x + w - S(3), y - h + S(2), S(2), h - S(4), gray(0.08))
        y = y - h
    end
end

local function tapePile(bb, cx, bottom, n, seed)
    local y = bottom
    for k = 1, n do
        local hv = hash(seed .. "t" .. k)
        local w, h = S(38), S(11)
        local x = cx - math.floor(w / 2) + (hv % S(5)) - S(2)
        cloth(bb, x, y - h, w, h, SPINE_SHADES[(hv % #SPINE_SHADES) + 1], seed .. "t" .. k)
        bb:lightenRect(x, y - h, w, S(3), 0.35)
        bb:paintBorder(x, y - h, w, h, 1, gray(0.9))
        y = y - h - 1
    end
end

--- A cassette seen from the front (w x h) with its top-left at x, y.
local function cassette(bb, x, y, w, h)
    bb:paintRoundedRect(x, y, w, h, gray(0.72), S(4))
    bb:paintBorder(x, y, w, h, 1, gray(0.95), S(4))
    local lx, ly, lw, lh = x + S(5), y + S(4), w - S(10), math.floor(h * 0.55)
    bb:paintRect(lx, ly, lw, lh, gray(0.05))
    local r = math.max(S(4), math.floor(lh * 0.28))
    for _i, hx in ipairs({ lx + math.floor(lw * 0.28), lx + math.floor(lw * 0.72) }) do
        bb:paintCircle(hx, ly + math.floor(lh / 2), r, Blitbuffer.COLOR_BLACK)
        bb:paintCircle(hx, ly + math.floor(lh / 2), r - math.max(1, S(2)), Blitbuffer.COLOR_WHITE)
    end
    -- the head opening at the bottom
    local hw = math.floor(w * 0.5)
    for i = 0, S(7) - 1 do
        local inset = math.floor((S(7) - i) * S(3) / S(7))
        bb:paintRect(x + math.floor((w - hw) / 2) - S(3) + inset, y + h - S(7) + i, hw + 2 * S(3) - 2 * inset, 1, gray(0.85))
    end
end

--- The miniature cover's label size: the largest from 9 down to 6 at which
--- every word of `label` fits `width` (a word wider than the cover is broken
--- mid-word: "Shelve / s" on the Paperwhite 3's Shelves card). `width_of(size,
--- word)` measures a word. Pure.
function Shop.miniLabelSize(label, width, width_of)
    for size = 9, 6, -1 do
        local fits = true
        for word in tostring(label or ""):gmatch("%S+") do
            if width_of(size, word) > width then fits = false; break end
        end
        if fits then return size end
    end
    return 6
end

local function miniCover(bb, x, bottom, w, h, label)
    bb:darkenRect(x + S(3), bottom - h + S(3), w, h - S(3), 0.3)
    bb:paintRect(x, bottom - h, w, h, gray(0.8))
    bb:paintBorder(x, bottom - h, w, h, math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
    Shelf().shadeRound(bb, x, bottom - h, S(5), h, 0.8)
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local TextWidget = require("ui/widget/textwidget")
    local tw = w - S(9)
    local size = Shop.miniLabelSize(label, tw, function(sz, word)
        local t = TextWidget:new{ text = word, face = Font:getFace("cfont", sz), bold = true }
        local ww = t:getWidth()
        t:free()
        return ww
    end)
    local tb = TextBoxWidget:new{ text = label, face = Font:getFace("cfont", size), bold = true, width = tw,
        fgcolor = Blitbuffer.COLOR_WHITE, bgcolor = gray(0.8), height = h - S(8), height_adjust = true, height_overflow_show_ellipsis = true }
    tb:paintTo(bb, x + S(6), bottom - h + S(4))
    tb:free()
    return x + w + S(6)
end

--- What stands in a compartment, in the room left of its card.
local function paintContents(bb, kind, room, info)
    local x, bottom, right, h = room.x, room.bottom, room.right, room.h
    local sd = info.seed or "" -- (lists: each compartment its own books)
    local spans = {}
    if kind == "spines" then
        local _, sp = spines(bb, x, bottom, right, h, sd .. "all")
        spans = sp
    elseif kind == "bookends" then
        local groups = math.max(1, math.min(3, info.libraries or 3))
        local per = math.max(2, math.floor(11 / groups))
        for g = 1, groups do
            local nx, sp = spines(bb, x, bottom, right - S(12), h * 0.95, sd .. "lib" .. g, per)
            for _i, s in ipairs(sp) do spans[#spans + 1] = s end
            x = nx + S(2)
            if g < groups and x + S(14) < right then x = bookend(bb, x, bottom, math.floor(h * 0.7)) end
        end
    elseif kind == "faceout" then
        local cw = math.min(S(42), math.floor(h * 0.62))
        x = miniCover(bb, x, bottom, cw, math.floor(h * 0.86), info.shelf_name or require("gzreader_servername").shelves())
        local _, sp = spines(bb, x, bottom, right, h * 0.95, sd .. "shelf")
        spans = sp
    elseif kind == "genres" then
        -- (the commonest genre's label face out, its books beside it)
        local cw = math.min(S(42), math.floor(h * 0.62))
        x = miniCover(bb, x, bottom, cw, math.floor(h * 0.86), info.genre_name or _("Genres"))
        local _, sp = spines(bb, x, bottom, right, h * 0.95, sd .. "genre")
        spans = sp
    elseif kind == "dividers" then
        local letters = info.letters or { "A", "M" }
        for g, l in ipairs(letters) do
            x = divider(bb, x, bottom, math.floor(h * 0.98), l)
            local nx, sp = spines(bb, x, bottom, right, h * 0.82, sd .. "au" .. g, 4)
            for _i, s in ipairs(sp) do spans[#spans + 1] = s end
            x = nx + S(2)
        end
    elseif kind == "piles" then
        local pw = S(52)
        local n = 0
        while x + pw <= right and n < 3 do
            n = n + 1
            flatPile(bb, x + math.floor(pw / 2), bottom, 3 + (hash("pile" .. n) % 4), "pile" .. n)
            x = x + pw + S(4)
        end
    elseif kind == "tapes" then
        local cw = math.min(S(64), math.floor((right - x) * 0.45))
        local ch = math.floor(cw * 0.63)
        cassette(bb, x, bottom - ch - S(2), cw, ch)
        x = x + cw + S(8)
        local n = 0
        while x + S(42) <= right and n < 2 do
            n = n + 1
            tapePile(bb, x + S(20), bottom, 4 + n, "tp" .. n)
            x = x + S(46)
        end
    elseif kind == "cds" then
        -- CD cases: one face out, the others' spines standing beside it
        local cw = math.min(S(46), math.floor(h * 0.7))
        local ch = math.floor(cw / 1.12)
        bb:paintRect(x + S(2), bottom - ch + S(2), cw, ch, gray(0.35))
        bb:paintRect(x, bottom - ch, cw, ch, gray(0.25))
        bb:paintRect(x, bottom - ch, math.max(3, math.floor(cw * 0.08)), ch, gray(0.55))
        bb:paintCircle(x + math.floor(cw * 0.55), bottom - math.floor(ch / 2), math.floor(ch * 0.32), gray(0.08))
        bb:paintCircle(x + math.floor(cw * 0.55), bottom - math.floor(ch / 2), math.max(2, math.floor(ch * 0.08)), gray(0.5))
        bb:paintBorder(x, bottom - ch, cw, ch, 1, Blitbuffer.COLOR_BLACK)
        x = x + cw + S(6)
        local n, sw = 0, math.max(4, S(7))
        while x + sw <= right and n < 9 do
            n = n + 1
            local sh = math.floor(ch * 1.0)
            bb:paintRect(x, bottom - sh, sw, sh, gray(({ 0.1, 0.7, 0.35, 0.85, 0.2 })[(hash(sd .. "cd" .. n) % 5) + 1]))
            bb:paintBorder(x, bottom - sh, sw, sh, 1, Blitbuffer.COLOR_BLACK)
            x = x + sw + 1
        end
    end
    if #spans > 0 then pcall(Shelf().paintDepth, bb, bottom, spans) end
end

---------------------------------------------------------------- the search slip

--- The search slip pinned to the wall (r = { x, y, w, h }): a magnifier, its
--- text, its letter; `hot` takes its place for taps and the 5-way.
function Shop.paintSlip(bb, menu, r, label, letter, hot)
    local sx, sy = r.x, r.y
    bb:paintRect(sx + S(2), sy + S(3), r.w, r.h, gray(0.3))
    bb:paintRect(sx, sy, r.w, r.h, Blitbuffer.COLOR_WHITE)
    bb:paintRect(sx + S(4), sy + r.h - S(8), r.w - S(8), 1, gray(0.25))
    bb:paintBorder(sx, sy, r.w, r.h, math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
    clip(bb, sx + math.floor(r.w / 2), sy, S(28))
    local rad = math.floor(r.h * 0.2)
    local mx, my = sx + S(12) + rad, sy + math.floor(r.h / 2) - S(2)
    bb:paintCircle(mx, my, rad, Blitbuffer.COLOR_BLACK, math.max(2, S(2)))
    for k = 0, math.floor(rad * 0.9) do
        bb:paintRect(mx + rad - S(1) + k, my + rad - S(1) + k, math.max(2, S(3)), math.max(2, S(3)), Blitbuffer.COLOR_BLACK)
    end
    local side = (letter and menu.is_enable_shortcut) and S(20) or 0
    text(bb, label, hand(20), mx + rad + S(14), sy + math.floor(r.h / 2),
        { middle = true, color = gray(0.6), max_width = r.w - S(60) - side })
    if side > 0 then badge(bb, menu, letter, sx + r.w - side - S(8), sy + math.floor((r.h - side) / 2), side) end
    if hot then
        hot.dimen = Geom:new{ x = sx, y = sy, w = r.w, h = r.h }
        if hot.focused then focusRing(bb, hot.dimen) end
    end
end

---------------------------------------------------------------- the page

local Page = WidgetContainer:extend{ w = 0, h = 0 }

function Page:getSize() return Geom:new{ w = self.w, h = self.h } end

--- A hold on a ledge's ornament: the ornament settings (gzreader_shelftheme.lua);
--- the books' and cards' own holds come first.
function Page:onGesture(ev)
    if not (ev and ev.ges == "hold" and ev.pos) then return false end
    local Theme = package.loaded["gzreader_shelftheme"]
    return Theme ~= nil and Theme.hold(self, ev.pos) or false
end

local function coverImage(book, w, h, kind)
    local Covers = require("gzreader_covers")
    local img = Covers.image(book.id, kind, w, h)
    if img then
        local ImageWidget = require("ui/widget/imagewidget")
        return ImageWidget:new{ image = img, image_disposable = false }, img:getWidth(), img:getHeight()
    end
    return standIn(book, w, h), w, h
end

Shop.TAPE_RATIO = 0.64 -- a cassette's height for its width

local function coversMod() return require("gzreader_covers") end

--- An audiobook (the Audiobooks page's ledges draw it as a cassette). Pure.
function Shop.isTape(book)
    return type(book) == "table" and type(book.primaryFileType) == "string" and book.primaryFileType:upper() == "AUDIOBOOK"
end

--- An audiobook on the Audiobooks page's ledges: a cassette facing out, w wide
--- with its foot on `bottom`, its label carrying the cover (`cover`, a widget
--- `cs` square at most, or nil) and the title and author. Returns its rect.
function Shop.paintTape(bb, x, bottom, w, book, cover, cs)
    local h = math.floor(w * Shop.TAPE_RATIO)
    local y = bottom - h
    bb:darkenRect(x + S(4), y + S(4), w, h, 0.3)
    bb:paintRoundedRect(x, y, w, h, gray(0.7), S(6))
    bb:paintBorder(x, y, w, h, 1, gray(0.95), S(6))
    for _i, c in ipairs({ { S(6), S(6) }, { w - S(7), S(6) }, { S(6), h - S(7) }, { w - S(7), h - S(7) } }) do
        bb:paintCircle(x + c[1], y + c[2], math.max(2, S(2)), gray(0.25))
    end
    -- the label: the cover on the left, the title and author beside it
    local lx, ly, lw, lh = x + S(11), y + S(9), w - S(22), math.floor(h * 0.6)
    bb:paintRect(lx, ly, lw, lh, gray(0.03))
    bb:paintRect(lx, ly, lw, S(4), gray(0.55))
    local tx = lx + S(5)
    if cover then
        local cy = ly + S(6) + math.floor((lh - S(9) - cs) / 2)
        pcall(function() cover:paintTo(bb, lx + S(5), cy) end)
        bb:paintBorder(lx + S(5), cy, cover:getSize().w, cover:getSize().h, 1, gray(0.5))
        tx = lx + S(10) + cover:getSize().w
    end
    local tw = lx + lw - tx - S(4)
    if tw > S(20) then
        local TextBoxWidget = require("ui/widget/textboxwidget")
        local title = TextBoxWidget:new{ text = book.title or "", face = hand(11), bold = true, width = tw,
            height = lh - S(10), height_adjust = true, height_overflow_show_ellipsis = true }
        local th = title:getSize().h
        local who = type(book.authors) == "table" and table.concat(book.authors, ", ") or book.author
        local by = (type(who) == "string" and who ~= "") and Font:getFace("cfont", 9) or nil
        local bh = by and require("ui/widget/textwidget"):new{ text = who, face = by }:getSize().h or 0
        -- (the author under the title when both fit on the label, else the title alone)
        local both = by and ly + S(7) + th + bh <= ly + lh
        local top = ly + S(6) + math.floor((lh - S(6) - th - (both and bh or 0)) / 2)
        title:paintTo(bb, tx, top)
        title:free()
        if both then text(bb, who, by, tx, top + th, { max_width = tw, color = gray(0.6) }) end
    end
    -- the window with the reels, and the head opening at the foot
    local wy = ly + lh + S(3)
    local ww, wh = math.floor(lw * 0.5), math.max(S(10), h - (wy - y) - S(12))
    local wx = lx + math.floor((lw - ww) / 2)
    bb:paintRoundedRect(wx, wy, ww, wh, gray(0.35), math.floor(wh / 2))
    for _i, cx in ipairs({ wx + math.floor(wh / 2) + S(2), wx + ww - math.floor(wh / 2) - S(2) }) do
        local r = math.floor(wh / 2) - S(2)
        if r > 1 then
            bb:paintCircle(cx, wy + math.floor(wh / 2), r, Blitbuffer.COLOR_WHITE)
            bb:paintCircle(cx, wy + math.floor(wh / 2), math.max(1, math.floor(r * 0.45)), gray(0.7))
        end
    end
    local hw = math.floor(w * 0.5)
    for k = 0, S(7) - 1 do
        local inset = math.floor((S(7) - k) * S(4) / S(7))
        bb:paintRect(x + math.floor((w - hw) / 2) - S(4) + inset, bottom - S(7) + k, hw + 2 * S(4) - 2 * inset, 1, gray(0.85))
    end
    return { x = x, y = y, w = w, h = h }
end

function Page:paintLedge(bb, ox, oy, i, L)
    local menu = self.menu
    local led = L.ledges[i]
    local spec = self.ledges[i]
    local sr = paintSign(bb, menu, { x = ox + led.sign.x, y = oy + led.sign.y, h = led.sign.h }, spec.label, spec.count, spec.letter)
    spec.sign_hot.dimen = Geom:new(sr)
    if spec.sign_hot.focused then focusRing(bb, sr) end
    local ledge = { x = ox + led.ledge.x, y = oy + led.ledge.y, w = led.ledge.w, h = led.ledge.h }
    local bottom = ledge.y
    local Sh = Shelf()
    local p = S(Sh.PAGES)
    local msg = #spec.books == 0 and (spec.loading and require("gzreader_servername").fix(_("Fetching from Grimmory…")) or spec.empty) or ""
    if msg ~= "" then
        text(bb, msg, hand(20), ox + math.floor(L.w / 2), bottom - math.floor(led.cover_h / 2), { center = true, middle = true, color = gray(0.7) })
    end
    for c, item in ipairs(spec.items) do
        local col = led.cols[c]
        local cx = ox + col.x
        if item.music then
            -- a CD case face out (gzreader_shopviews.lua), ON KINDLE / NEW on it
            local Views = require("gzreader_shopviews")
            local MC = require("gzreader_musiccovers")
            local bw = math.min(led.box_w, col.w - S(4))
            local bh = math.floor(bw / Views.CD_RATIO)
            local x, y = cx + math.floor((col.w - bw) / 2), bottom - bh
            local hw = math.max(3, math.floor(bw * 0.07))
            local plugin = self.browser and self.browser.plugin
            Views.paintCase(bb, x, y, bw, bh, item.music, plugin and MC.image(plugin, item.music, bw - hw - S(4), bh - S(4)))
            item.hot.dimen = Geom:new{ x = x, y = y, w = bw, h = bh }
            local tag = plugin and MC.downloaded(plugin, item.music) and _("ON KINDLE") or (spec.kind == "recent" and _("NEW")) or nil
            if tag then
                local TextWidget = require("ui/widget/textwidget")
                local t = TextWidget:new{ text = tag, face = Font:getFace("cfont", 8), bold = true, fgcolor = Blitbuffer.COLOR_WHITE }
                local tsz = t:getSize()
                bb:paintRect(x + hw + S(4), y + bh - tsz.h - S(5), tsz.w + S(6), tsz.h, Blitbuffer.COLOR_BLACK)
                t:paintTo(bb, x + hw + S(7), y + bh - tsz.h - S(5))
                t:free()
            end
            if item.hot.focused then focusRing(bb, item.hot.dimen) end
        elseif item.book then
            local x, y, iw, ih
            if Shop.isTape(item.book) then
                -- an audiobook: a cassette facing out, its cover and name on the label
                local tw = col.w - S(6)
                local cs = math.floor(tw * Shop.TAPE_RATIO * 0.42)
                local widget = cs >= S(16) and coversMod().image(item.book.id, self.cover_kind, cs, cs) or nil
                local ImageWidget = require("ui/widget/imagewidget")
                local cw = widget and ImageWidget:new{ image = widget, image_disposable = false } or nil
                local r = Shop.paintTape(bb, cx + math.floor((col.w - tw) / 2), bottom, tw, item.book, cw, cs)
                if cw and cw.free then cw:free() end
                x, y, iw, ih = r.x, r.y, r.w, r.h
            else
                local widget
                widget, iw, ih = coverImage(item.book, led.box_w, led.box_h, self.cover_kind)
                x = cx + math.floor((col.w - iw - p) / 2)
                y = bottom - ih - p
                Sh.paintBook(bb, widget, x, y, iw, ih)
                if widget.free then widget:free() end
            end
            item.hot.dimen = Geom:new{ x = x, y = y, w = iw, h = ih }
            if spec.kind == "continue" then
                -- a ribbon, and how far you are on a strip at the bottom
                ribbon(bb, x + iw - S(16), y - S(2), S(9), math.min(S(26), math.floor(ih * 0.25)), Blitbuffer.COLOR_BLACK)
                local pct = tonumber(item.book.readProgress)
                if pct then
                    local sh = S(16)
                    local sy = y + ih - sh - S(3)
                    local sx, sw = x + S(8), iw - S(12)
                    bb:paintRect(sx, sy, sw, sh, Blitbuffer.COLOR_WHITE)
                    bb:paintBorder(sx, sy, sw, sh, 1, Blitbuffer.COLOR_BLACK)
                    local TextWidget = require("ui/widget/textwidget")
                    local lt = TextWidget:new{ text = T("%1%", math.floor(pct + 0.5)), face = Font:getFace("cfont", 10), bold = true }
                    local lsz = lt:getSize()
                    lt:paintTo(bb, sx + sw - S(3) - lsz.w, sy + math.floor((sh - lsz.h) / 2))
                    lt:free()
                    local bw = sw - lsz.w - S(12)
                    if bw > S(10) then
                        local by = sy + math.floor(sh / 2) - S(2)
                        bb:paintBorder(sx + S(4), by, bw, S(5), 1, Blitbuffer.COLOR_BLACK)
                        bb:paintRect(sx + S(4), by, math.floor(bw * math.max(0, math.min(100, pct)) / 100), S(5), Blitbuffer.COLOR_BLACK)
                    end
                end
            else
                -- a "new" tag on the top corner
                local TextWidget = require("ui/widget/textwidget")
                local t = TextWidget:new{ text = _("NEW"), face = Font:getFace("cfont", 9), bold = true, fgcolor = Blitbuffer.COLOR_WHITE }
                local tsz = t:getSize()
                local tx, ty = x + iw - tsz.w - S(8), y + S(4)
                bb:paintRect(tx - S(3), ty, tsz.w + S(6), tsz.h, Blitbuffer.COLOR_BLACK)
                t:paintTo(bb, tx, ty)
                t:free()
            end
            if item.hot.focused then focusRing(bb, item.hot.dimen) end
        else
            local r = paintBundle(bb, { x = cx, w = col.w }, bottom, led.box_h, item.label, spec.kind)
            item.hot.dimen = Geom:new{ x = r.x, y = r.y, w = r.w, h = r.h }
            if item.hot.focused then focusRing(bb, item.hot.dimen) end
        end
    end
    paintLedge(bb, ledge)
    -- an ornament where the ledge has a place free (fewer books than places)
    local free = led.cols[#spec.items + 1]
    local last = led.cols[#led.cols]
    if free and last and msg == "" then
        pcall(function()
            local Theme = require("gzreader_shelftheme")
            -- (when the Catalog has them; the lower ledge first, as many ledges as the count allows)
            if not Theme.placeOn("catalog") or i <= 2 - math.min(Theme.count(), 2) then return end
            Theme.paintOrnament(bb, "catalog", ox + free.x, ox + last.x + last.w, bottom, led.box_h, i, self)
        end)
    end
end

--- A compartment of the bookcase (x, y, w, h): its back, its board, what
--- stands in it and its card (spec = { kind, name, sub, letter, hot }).
--- kind "empty": nothing, cobwebs in its corners.
--- kind "account": the Grimmory or Plex card, filling it.
function Shop.paintCompartment(bb, menu, x, y, w, h, spec, info)
    -- the back of the compartment, darker at the top (the shelf above's shadow)
    -- (on a colour screen: the shelves' wood, its back a pale wash of it)
    wood(bb, x, y, w, h, 0.1)
    for i = 0, S(6) - 1 do bb:darkenRect(x, y + i, w, 1, 0.4 * (1 - i / S(6))) end
    local board_h = S(10)
    local by = y + h - board_h
    for i = 0, board_h - 1 do wood(bb, x, by + i, w, 1, 0.62 - 0.2 * i / board_h) end
    wood(bb, x, by, w, math.max(2, S(3)), 0.25)
    if spec.kind == "account" then
        -- the account card (Grimmory's, Plex's): the whole compartment
        local cx, cy = x + S(8), y + S(9)
        local card_w, card_h = w - S(16), by - cy - S(3)
        bb:paintRect(cx + S(3), cy + S(3), card_w, card_h, gray(0.35))
        bb:paintRect(cx, cy, card_w, card_h, Blitbuffer.COLOR_WHITE)
        bb:paintBorder(cx, cy, card_w, card_h, math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
        clip(bb, cx + math.floor(card_w / 2), cy, S(20))
        local side = (spec.letter and menu.is_enable_shortcut) and S(20) or 0
        local inner = card_w - S(20) - (side > 0 and side + S(6) or 0)
        -- (the name and the line under it, together in the middle of the card)
        local TextWidget = require("ui/widget/textwidget")
        local name_face, sub_face = hand(20), Font:getFace("cfont", 11)
        local function height(str, face)
            local t = TextWidget:new{ text = str ~= "" and str or " ", face = face }
            local hh = t:getSize().h
            t:free()
            return hh
        end
        local nh, sh = height(spec.name or "", name_face), height(spec.sub or "", sub_face)
        local ty = cy + math.max(S(2), math.floor((card_h - nh - sh) / 2))
        text(bb, spec.name or "", name_face, cx + S(10), ty, { max_width = inner })
        text(bb, spec.sub or "", sub_face, cx + S(10), ty + nh, { color = gray(0.8), max_width = inner })
        if side > 0 then badge(bb, menu, spec.letter, cx + card_w - side - S(6), cy + card_h - side - S(6), side) end
        if spec.hot then
            spec.hot.dimen = Geom:new{ x = x, y = y, w = w, h = h }
            if spec.hot.focused then
                bb:paintBorder(cx - S(4), cy - S(4), card_w + S(8), card_h + S(8), math.max(2, S(3)), Blitbuffer.COLOR_BLACK)
            end
        end
        return
    end
    if spec.kind == "empty" then
        local Sh = Shelf()
        local r = math.min(S(70), math.floor((h - board_h) * 0.75))
        if Sh.cobweb then
            Sh.cobweb(bb, x + 1, y + 1, 1, 1, r)
            Sh.cobweb(bb, x + w - 2, by - 1, -1, -1, math.floor(r * 0.7))
        end
        return
    end
    -- the card on the right, as wide as its name (an author's full name:
    -- 1.22.2 cut long ones off), at most most of the compartment
    local TextWidget = require("ui/widget/textwidget")
    local probe = TextWidget:new{ text = spec.name or "", face = hand(19) }
    local name_w = probe:getSize().w
    probe:free()
    local card_w = math.max(math.min(S(118), math.floor(w * 0.44)), math.min(name_w + S(16), math.floor(w * 0.72)))
    local card_h = math.min(h - S(18), S(62))
    local cx, cy = x + w - card_w - S(6), by - card_h
    -- what stands in it, left of the card
    paintContents(bb, spec.kind, { x = x + S(8), bottom = by, right = cx - S(8), h = math.min(h - S(12), S(70)) }, info or {})
    bb:paintRect(cx + S(3), cy + S(3), card_w, card_h, gray(0.35))
    bb:paintRect(cx, cy, card_w, card_h, Blitbuffer.COLOR_WHITE)
    bb:paintBorder(cx, cy, card_w, card_h, math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
    clip(bb, cx + math.floor(card_w / 2), cy, S(20))
    local name_sz = text(bb, spec.name or "", hand(19), cx + S(7), cy + S(4), { max_width = card_w - S(12) })
    local side = (spec.letter and menu.is_enable_shortcut) and S(20) or 0
    text(bb, spec.sub or "", Font:getFace("cfont", 10), cx + S(7), cy + S(5) + name_sz.h,
        { color = gray(0.8), max_width = card_w - S(12) - (side > 0 and side + S(4) or 0) })
    if side > 0 then badge(bb, menu, spec.letter, cx + card_w - side - S(5), cy + card_h - side - S(5), side) end
    if spec.hot then
        spec.hot.dimen = Geom:new{ x = x, y = y, w = w, h = h }
        if spec.hot.focused then
            bb:paintBorder(cx - S(4), cy - S(4), card_w + S(8), card_h + S(8), math.max(2, S(3)), Blitbuffer.COLOR_BLACK)
        end
    end
end

function Page:paintCell(bb, ox, oy, k, L)
    local cell = L.cells[k]
    local spec = self.cells[k]
    if not spec then return end
    Shop.paintCompartment(bb, self.menu, ox + cell.x, oy + cell.y, cell.w, cell.h, spec, self.info)
end

function Page:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    if package.loaded["gzreader_shelftheme"] then package.loaded["gzreader_shelftheme"].forget(self) end
    local L = self.L
    local menu = self.menu
    paintWall(bb, x, y, self.w, self.h)
    -- the search slip
    Shop.paintSlip(bb, menu, { x = x + L.slip.x, y = y + L.slip.y, w = L.slip.w, h = L.slip.h },
        self.search_text or _("Search titles, authors, series…"), self.search_letter, self.search_hot)
    -- the ledges
    for i = 1, 2 do self:paintLedge(bb, x, y, i, L) end
    -- the bookcase
    local c = L.case
    local cx, cy = x + c.x, y + c.y
    bb:paintRect(cx + S(4), cy + S(4), c.w, c.h, gray(0.25))
    wood(bb, cx, cy, c.w, c.h, 0.86)
    for i = 0, c.top - 1 do wood(bb, cx - S(2), cy + i, c.w + S(4), 1, 0.7 + 0.15 * i / c.top) end
    for k = 1, #L.cells do self:paintCell(bb, x, y, k, L) end
end

---------------------------------------------------------------- shared with the lists' views

Shop.Hot = Hot
Shop.draw = {
    gray = gray, wood = wood, cloth = cloth, text = text, badge = badge, focusRing = focusRing, clip = clip, wall = paintWall,
    sign = paintSign, ledge = paintLedge, ribbon = ribbon, bundle = paintBundle, spine = spine,
    spines = spines, flatPile = flatPile, tapePile = tapePile, cassette = cassette, cover = coverImage,
    hand = hand, hash = hash, slip = Shop.paintSlip, standIn = standIn,
}

---------------------------------------------------------------- building it

local function entryById(m)
    local by = {}
    for i, e in ipairs(m.item_table) do
        if type(e) == "table" and e.gz_id then by[e.gz_id] = { entry = e, idx = i } end
    end
    return by
end

local function letterOf(m, idx)
    local per = m.perpage or #m.item_table
    if not idx or idx > per or not m.is_enable_shortcut then return nil end
    return m.item_shortcuts and m.item_shortcuts[idx]
end

Shop.entryById, Shop.letterOf = entryById, letterOf

--- The bookshop, the magazine stand and the order desk are one page, whatever
--- the list under them says: a list of ZenOS rows (gzreader_rows.lua) takes as
--- many rows a page as fit their height, so the Requests page's 49 rows made
--- 5 pages and the Menu's ‹ 1 / 5 › showed under the desk's counter.
function Shop.onePage(m)
    local n = math.max(1, #(m.item_table or {}))
    if (m.perpage or 0) < n then m.perpage = n end
    m.page_num, m.page = 1, 1
end

--- Draw the bookshop in place of the root list (m: the browser's Menu).
function Shop.build(m, browser, select_number, no_recalculate_dimen)
    local old_dimen = m.dimen and m.dimen:copy()
    m.layout = {}
    m.item_group:clear()
    m.page_info:resetLayout()
    m.return_button:resetLayout()
    m.content_group:resetLayout()
    -- one page, whatever the lists before it used (tiles: 9 a page)
    if m.items_per_page ~= #m.item_table then
        m.items_per_page = #m.item_table
        no_recalculate_dimen = false
    end
    m:_recalculateDimen(no_recalculate_dimen)
    Shop.onePage(m)
    local W = m.item_dimen.w
    -- (one page: its page numbers aren't shown, the bookshop takes their room)
    local H = m.available_height
    pcall(function()
        local Size = require("ui/size")
        H = H + math.max(m.page_return_arrow:getSize().h, m.page_info_text:getSize().h) + Size.padding.button
    end)
    local section = m.item_table.gz_catalog or "books"
    -- (not signed in to Grimmory: the slip says so, the shelves stay empty)
    local signed_out = m.item_table.gz_signed_out and true or false
    -- the Magazines page: a magazine stand (gzreader_magstand.lua)
    if section == "magazines" and not signed_out then
        return require("gzreader_magstand").build(m, browser, W, H, select_number, old_dimen)
    end
    -- the Requests page: the order desk (gzreader_orderdesk.lua)
    if section == "requests" and not signed_out then
        return require("gzreader_orderdesk").build(m, browser, W, H, select_number, old_dimen)
    end
    local L = Shop.layout(W, H)
    if not L.fits then return false end
    local by = entryById(m)
    local pspec = Shop.pageSpec(section, signed_out)
    -- (each page's own search line: 1.28.0's Audiobooks and Music slips
    -- looked only for the Books page's and did nothing when tapped)
    local search = by.search or by.ab_search or by.mu_search
    local Covers = require("gzreader_covers")
    Covers.beginPage()
    local page = Page:new{ w = W, h = H, L = L, menu = m, cover_kind = pspec.cover_kind, browser = browser,
        search_text = signed_out and search and search.entry.text or pspec.search }
    local function hot(entry)
        local h = Hot:new{ menu = m, entry = entry, shop = page }
        page[#page + 1] = h
        return h
    end
    -- the slip
    page.search_hot = hot(search and search.entry)
    page.search_letter = search and letterOf(m, search.idx)
    m.layout[1] = { page.search_hot }
    -- the ledges
    local st = Shop.lists(browser, section)
    local wanted, music_wanted = {}, {}
    page.ledges = {}
    local Browser_ = require("gzreader_browser")
    local audio = section == "audiobooks"
    for i, lspec in ipairs(pspec.ledges) do
        local root = by[lspec.id]
        local readable = pspec.music and function(it) return it.key ~= nil end
            or audio and Browser_.isAudiobook or browser.isReadable or Browser_.isReadable
        local hide = not (pspec.music or audio) and require("gzreader_magazines").hider(browser.plugin) or nil
        local books = Shop.ledgeBooks(st[lspec.key], hide and function(b) return readable(b) and not hide(b) end or readable)
        local spec = {
            kind = lspec.kind,
            label = lspec.label,
            count = #books > 0 and tostring(#books) or nil,
            letter = root and letterOf(m, root.idx),
            books = books, items = {},
            loading = st.loading and not st.fetched,
            empty = signed_out and "" or lspec.empty,
        }
        spec.sign_hot = hot(root and root.entry)
        local row = {}
        for k = 1, math.min(Shop.SHOWN, #books) do
            local book = books[k]
            local item
            if pspec.music then
                -- (an album or playlist: opens it, as in its list)
                local tab = browser.music_tab
                item = { music = book, hot = hot({ text = book.title, gz_music = book,
                    callback = function() if tab then tab:openItem(book) end end }) }
                music_wanted[#music_wanted + 1] = book
            else
                local entry = audio and browser:audiobookItem(book) or browser:bookItem(book)
                item = { book = book, hot = hot(entry) }
                wanted[#wanted + 1] = { id = book.id, kind = pspec.cover_kind }
            end
            spec.items[#spec.items + 1] = item
            row[#row + 1] = item.hot
        end
        if #books > 0 then
            local item = { label = Shop.moreText(#books), hot = hot(root and root.entry) }
            spec.items[#spec.items + 1] = item
            row[#row + 1] = item.hot
        end
        if #row == 0 then row[1] = spec.sign_hot end
        m.layout[#m.layout + 1] = row
        page.ledges[i] = spec
    end
    -- the compartments
    local known = Shop.known(browser)
    local idx = known.index
    local info = {}
    do
        local libs = 0
        for _k, c in pairs(idx and idx.libraries or {}) do if (tonumber(c) or 0) > 0 then libs = libs + 1 end end
        info.libraries = libs > 0 and libs or nil
        for _i, sh in ipairs(type(known.shelves) == "table" and known.shelves or {}) do
            if type(sh) == "table" and type(sh.name) == "string" and not sh.magic then info.shelf_name = sh.name; break end
        end
        local top
        for name, c in pairs(idx and idx.genres or {}) do
            if not top or c > top[2] or (c == top[2] and name < top[1]) then top = { name, c } end
        end
        info.genre_name = top and top[1] or nil
        local names = {}
        for name in pairs(idx and idx.authors or {}) do names[#names + 1] = name end
        if #names > 1 then
            table.sort(names, function(a, b) return a:lower() < b:lower() end)
            local first = names[1]:sub(1, 1):upper()
            local mid = names[math.floor(#names / 2) + 1]:sub(1, 1):upper()
            if first:match("%a") and mid:match("%a") then info.letters = first ~= mid and { first, mid } or { first } end
        end
    end
    page.info = info
    page.cells = {}
    local names = {
        all = _("All books"), libraries = _("Libraries"), shelves = require("gzreader_servername").shelves(), authors = _("Authors"),
        series = _("Series"), audiobooks = _("Audiobooks"), genres = _("Genres"),
    }
    local comps = Shop.arrange(pspec.compartments, function(id) return by[id] ~= nil end, section == "books" or signed_out, #L.cells)
    local row
    for k, comp in ipairs(comps) do
        local spec = { kind = comp.kind }
        local root = comp.id and by[comp.id]
        if comp.id and (root or (section == "books" and not signed_out)) then
            -- (Books: its names and counts from what's kept; the other pages: the line's own)
            local e = root and root.entry
            spec.name = names[comp.id] or (e and e.text)
            spec.sub = names[comp.id] and Shop.cardText(comp.id, known) or (e and e.mandatory) or ""
            spec.letter = root and letterOf(m, root.idx)
            spec.hot = hot(e)
        elseif comp.id then
            spec.kind = "empty" -- (not on this page now: cobwebs)
        end
        page.cells[k] = spec
        if k % 2 == 1 then row = {}; m.layout[#m.layout + 1] = row end
        if spec.hot then row[#row + 1] = spec.hot end
    end
    page.L = L
    table.insert(m.item_group, page)
    m._gz_shop = page
    -- start on the first cover (or what's there); back from a list: on
    -- what opened it
    -- (not signed in: on the slip, which signs in)
    local fx, fy = 1, (m.layout[2] and not signed_out) and 2 or 1
    local back = m._gz_shop_last or (select_number and m.item_table[select_number])
    if back then
        for y, r in ipairs(m.layout) do
            for x, h in ipairs(r) do
                -- (or the same card on a page made again)
                if h.entry == back or (type(back) == "table" and back.gz_id and type(h.entry) == "table" and h.entry.gz_id == back.gz_id) then
                    fx, fy = x, y
                end
            end
        end
    end
    m:updatePageInfo(fy)
    if fx > 1 and Device:hasDPad() then m:moveFocusTo(fx, fy) end
    m:mergeTitleBarIntoLayout()
    UIManager:setDirty(m.show_parent, function()
        return "ui", old_dimen and old_dimen:combine(m.dimen) or m.dimen
    end)
    -- covers not on the Kindle yet: fetch them, then draw the page again
    local items = m.item_table
    Covers.fetch(browser.plugin, wanted, function(got)
        if got > 0 and m.item_table == items and not m._gz_closed and Shop.applies(m) then pcall(m.updateItems, m) end
    end)
    if #music_wanted > 0 then
        require("gzreader_musiccovers").fetch(browser.plugin, music_wanted, function(got)
            if got > 0 and m.item_table == items and not m._gz_closed and Shop.applies(m) then pcall(m.updateItems, m) end
        end)
    end
end

--- Take over the browser's root page in the bookshelf view.
function Shop.apply(browser)
    local m = browser.menu
    if not m or m._gz_bookshop then return end
    m._gz_bookshop = true
    local orig_update = m.updateItems
    m.updateItems = function(menu, select_number, no_recalculate_dimen)
        if Shop.applies(menu) and not menu._gz_shop_failed then
            local ok, res = pcall(Shop.build, menu, browser, select_number, no_recalculate_dimen)
            if ok and res ~= false then return end
            local err = res
            if not ok then
                require("gzreader_log").warn("bookshop:", tostring(err))
                menu._gz_shop_failed = true
            end
        end
        menu._gz_shop = nil
        -- the lists: in the bookshop's style too (gzreader_shopviews.lua)
        -- (not the Library: its own Covers or List, gzreader_library.lua)
        local kind = Shop.bookshelf() and not menu._gz_view_failed and not (type(menu.item_table) == "table" and menu.item_table.gz_library)
            and not menu._gz_library_mode -- (nor what Browse or a search opens over it: the Library's look stays)
            and require("gzreader_shopviews").kindOf(menu.item_table)
        if kind then
            local ok, res = pcall(require("gzreader_shopviews").build, menu, browser, kind, select_number, no_recalculate_dimen)
            if ok and res then return end
            if not ok then
                require("gzreader_log").warn("bookshop list:", tostring(res))
                menu._gz_view_failed = true
            end
        end
        menu._gz_view = nil
        return orig_update(menu, select_number, no_recalculate_dimen)
    end
    -- what's opened from it (a tap, Press or its letter): back from it, the
    -- focus is on it again
    local orig_select = m.onMenuSelect
    m.onMenuSelect = function(menu, item, ...)
        if menu._gz_shop then menu._gz_shop_last = item end
        return orig_select(menu, item, ...)
    end
    -- (it was drawn as a list before this: draw it again)
    if Shop.applies(m) then pcall(m.updateItems, m) end
end

return Shop
