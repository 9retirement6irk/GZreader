-- Where GZreader keeps things (gzreader_places.lua): the one GZreader folder
-- beside KOReader, the Nook's folder on its card, and a Kobo's own library
-- kept out of GZreader's folders. (The move from KOReader's place in 1.35 is
-- gone: no start checks for the old layout any more.)
--   luajit places_test.lua <repo> <koreader base> <work dir>
local REPO, KO, WORK = arg[1], arg[2], arg[3]
package.path = REPO .. "/plugins/gzreader.koplugin/?.lua;" .. KO .. "/frontend/?.lua;" .. KO .. "/?.lua;" .. package.path
package.cpath = KO .. "/?.so;" .. KO .. "/libs/?.so;" .. package.cpath
local ok_lfs = pcall(require, "libs/libkoreader-lfs")
if not ok_lfs then
    -- (no KOReader libraries for this machine: LuaFileSystem as it)
    package.preload["libs/libkoreader-lfs"] = function() return require("lfs") end
end

local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end
local function write(p, s)
    os.execute("mkdir -p '" .. p:match("^(.*)/[^/]*$") .. "'")
    local f = assert(io.open(p, "wb")); f:write(s); f:close()
end
local function read(p) local f = io.open(p, "rb"); if not f then return nil end; local s = f:read("*a"); f:close(); return s end
local lfs = require("libs/libkoreader-lfs")
local function isDir(p) return lfs.attributes(p, "mode") == "directory" end

print("== where GZreader looks (gzreader_places)")
local P = dofile(REPO .. "/plugins/gzreader.koplugin/gzreader_places.lua")
do
    os.execute("mkdir -p '" .. WORK .. "/us/GZreader/app'")
    P.app_dir = WORK .. "/us/GZreader/app"
    check(P.isNew() and P.root() == WORK .. "/us/GZreader" and P.books("x") == WORK .. "/us/GZreader/books"
        and P.music("x") == WORK .. "/us/GZreader/music" and P.audiobooks("x") == WORK .. "/us/GZreader/audiobooks"
        and P.notes("notes.json", "x") == WORK .. "/us/GZreader/notes/notes.json", "in GZreader/app: books, music, audiobooks, notes beside it")
    P.app_dir = "/mnt/us/koreader"
    check(not P.isNew() and P.root() == nil and P.books("old") == "old" and P.notes("notes.json", "old") == "old",
        "anywhere else (the emulator's tree, the tests): the places the caller gives")
    P.app_dir = "/mnt/us/gzreader/app"
    check(P.isNew(), "…the drive's capitals don't matter (gzreader/app is GZreader/app)")
    P.app_dir = "/mnt/us/Other/app"
    check(not P.isNew(), "an app folder elsewhere: not GZreader's")
end

print("== the Nook: GZreader's folder on its card")
do
    -- (os.getenv can't be set from Lua: Places asks it, so it's stood in for the block)
    local real_getenv = os.getenv
    local card = WORK .. "/card"
    os.execute("rm -rf '" .. card .. "' && mkdir -p '" .. card .. "'")
    os.getenv = function(k) if k == "GZ_NOOK_HOME" then return card .. "/" end return real_getenv(k) end -- luacheck: ignore
    P.app_dir = WORK .. "/data/gzreader"
    check(P.root() == card .. "/GZreader" and isDir(card .. "/GZreader") and P.books("old") == card .. "/GZreader/books"
        and isDir(card .. "/GZreader/books"),
        "the program on /data, everything else in GZreader/ on the card, made when it isn't there (a new Nook needs no marker)")
    os.getenv = function(k) if k == "GZ_NOOK_HOME" then return WORK .. "/no-card" end return real_getenv(k) end -- luacheck: ignore
    check(P.root() == nil and P.books("old") == "old", "no card there (it's a USB drive on a computer): the caller's places, nothing made")
    os.getenv = function(k) if k == "GZ_NOOK_HOME" then return "" end return real_getenv(k) end -- luacheck: ignore
    check(P.nookRoot() == nil, "not a Nook: no such folder")
    os.getenv = real_getenv -- luacheck: ignore
end

print("== a Kobo: its library leaves GZreader's own folders alone")
do
    local conf = WORK .. "/Kobo eReader.conf"
    write(conf, "[ApplicationPreferences]\nfoo=1\n\n[FeatureSettings]\nExcludeSyncFolders=(\\\\.(?!kobo|adobe).+|([^.][^/]*/)+\\\\..+)\n")
    check(P.koboExclude(conf) and read(conf):find("ExcludeSyncFolders=((\\\\.(?!kobo|adobe).+|([^.][^/]*/)+\\\\..+))|GZreader/(app|notes|music|audiobooks)(/.*)?", 1, true),
        "the Kobo's own line kept, GZreader's folders added")
    local once = read(conf)
    check(not P.koboExclude(conf) and read(conf) == once, "…once")
    write(conf, "[ApplicationPreferences]\nfoo=1\n")
    check(P.koboExclude(conf) and read(conf):find("[FeatureSettings]\nExcludeSyncFolders=(", 1, true)
        and read(conf):find("|GZreader/(app|notes|music|audiobooks)(/.*)?", 1, true), "no such line: hidden folders and GZreader's (a section of its own)")
    check(P.koboExclude(WORK .. "/none.conf") == false, "no settings file: nothing written")
end

print("== a program kept outside the drive (an installer's /var/local/gzreader): its books into GZreader/, once")
do
    local F = dofile(REPO .. "/plugins/gzreader.koplugin/gzreader_drivefolder.lua")
    local said = {}
    F.log = function(t) said[#said + 1] = t end
    local base = WORK .. "/outside"
    os.execute("rm -rf '" .. base .. "'")
    local us, app = base .. "/mnt/us", base .. "/var/local/gzreader"
    local G = us .. "/GZreader"
    -- the drive as such a Kindle has it (the layout from before 1.35), with the empty new folders a first start once made
    write(G .. "/Twilight.epub", "a book")
    write(G .. "/Twilight.sdr/metadata.epub.lua", 'return { ["doc_path"] = "' .. G .. '/Twilight.epub", ["percent_finished"] = 0.5 }\n')
    write(G .. "/Cabin Fever.epub", "another")
    write(G .. "/Audiobooks/A Walk in the Woods.epub", "a stand-in")
    write(G .. "/Music/Album.epub", "a stand-in")
    write(G .. "/.gzreader-library.json", '{"books":[]}')
    write(G .. "/.gzsync/keys.json", "{}")
    write(G .. "/.audiobooks/77/index.json", '{"dir":"' .. G .. '/.audiobooks/77","files":["' .. G .. '\\/.audiobooks\\/77\\/c0.aac"]}')
    write(G .. "/.audiobooks/77/c0.aac", "aac")
    write(G .. "/.music/album1/music.json", '{"dir":"' .. G .. '/.music/album1"}')
    write(G .. "/.podcasts/ep1.mp3", "mp3")
    for _i, d in ipairs({ "books", "music", "audiobooks", "notes" }) do os.execute("mkdir -p '" .. G .. "/" .. d .. "'") end
    write(app .. "/settings.reader.lua", 'return { ["home_dir"] = "' .. G .. '", ["lastfile"] = "' .. G .. '/Twilight.epub", ["other"] = "/mnt/us/documents/x.pdf" }\n')
    write(app .. "/history.lua", 'return { [1] = { ["file"] = "' .. G .. '/Cabin Fever.epub", ["time"] = 5 } }\n')
    write(app .. "/settings/gzreader.lua", 'return { ["library_dir"] = "' .. G .. '", ["downloads"] = { ["212"] = { ["path"] = "' .. G .. '/Twilight.epub" } },'
        .. ' ["podcast"] = "' .. G .. '/.podcasts/ep1.mp3", ["notes"] = "' .. app .. '/settings/gzreader-notes.json", ["sync"] = "' .. G .. '/.gzsync/keys.json" }\n')
    write(app .. "/settings/gzreader-notes.json", '{"notes":[]}')
    write(app .. "/settings/gzreader-drawings/d1.json", "{}")
    write(app .. "/cache/gzreader-notes/a.png", "png")
    write(app .. "/settings/docprops_cache.sqlite", "cache")
    check(F.outside("/var/local/gzreader") and not F.outside("/mnt/us/GZreader/app") and not F.outside("/mnt/us/koreader") and not F.outside(nil),
        "only a program in /var/local is one kept outside the drive")
    check(F.early(base .. "/elsewhere", us) == nil and isDir(G .. "/.music"), "a program anywhere else: nothing moved")
    F.OUTSIDE = { base .. "/var/local/" }
    check(F.early(app, base .. "/no-drive") == nil and isDir(G .. "/.music"), "no drive there: nothing moved")
    local root = F.early(app, us)
    check(root == G and said[#said]:find("done: ", 1, true) ~= nil, "moved: " .. tostring(said[#said]))
    check(read(G .. "/books/Twilight.epub") == "a book" and read(G .. "/books/Cabin Fever.epub") == "another" and isDir(G .. "/books/Twilight.sdr")
        and read(G .. "/books/Audiobooks/A Walk in the Woods.epub") == "a stand-in" and read(G .. "/books/Music/Album.epub") == "a stand-in"
        and read(G .. "/books/.gzreader-library.json") ~= nil and lfs.attributes(G .. "/Twilight.epub") == nil and lfs.attributes(G .. "/Audiobooks") == nil,
        "the books, their .sdr folders and the players' stand-ins are in GZreader/books; none left at the top")
    check(read(G .. "/audiobooks/77/c0.aac") == "aac" and read(G .. "/music/album1/music.json") ~= nil and read(G .. "/podcasts/ep1.mp3") == "mp3"
        and lfs.attributes(G .. "/.audiobooks") == nil and lfs.attributes(G .. "/.music") == nil and lfs.attributes(G .. "/.podcasts") == nil,
        "the downloads in audiobooks, music and podcasts; the hidden folders gone (the empty ones made before took them in)")
    check(read(G .. "/.gzsync/keys.json") == "{}" and lfs.attributes(G .. "/books/.gzsync") == nil, "the sync page's folder stays at the top")
    check(read(G .. "/notes/notes.json") == '{"notes":[]}' and read(G .. "/notes/drawings/d1.json") == "{}" and read(G .. "/notes/files/a.png") == "png"
        and lfs.attributes(app .. "/settings/gzreader-notes.json") == nil and lfs.attributes(app .. "/cache/gzreader-notes") == nil,
        "the notes kept, their drawings and attachments: out of the program's folder into GZreader/notes")
    local rs, hs, gs = read(app .. "/settings.reader.lua"), read(app .. "/history.lua"), read(app .. "/settings/gzreader.lua")
    check(rs:find('"home_dir"] = "' .. G .. '/books"', 1, true) and rs:find('"lastfile"] = "' .. G .. '/books/Twilight.epub"', 1, true)
        and rs:find('"/mnt/us/documents/x.pdf"', 1, true) and hs:find('"' .. G .. '/books/Cabin Fever.epub"', 1, true),
        "KOReader's settings and reading history follow the books (a book elsewhere stays as it was)")
    check(gs:find('"library_dir"] = "' .. G .. '/books"', 1, true) and gs:find('"path"] = "' .. G .. '/books/Twilight.epub"', 1, true)
        and gs:find('"podcast"] = "' .. G .. '/podcasts/ep1.mp3"', 1, true) and gs:find('"notes"] = "' .. G .. '/notes/notes.json"', 1, true)
        and gs:find('"sync"] = "' .. G .. '/.gzsync/keys.json"', 1, true),
        "GZreader's own state: the books' folder, downloads, podcasts, notes in their new places; the sync page's folder as it was")
    check(read(G .. "/books/Twilight.sdr/metadata.epub.lua"):find('"' .. G .. '/books/Twilight.epub"', 1, true)
        and read(G .. "/music/album1/music.json"):find('"' .. G .. '/music/album1"', 1, true)
        and read(G .. "/audiobooks/77/index.json"):find('"' .. G .. '/audiobooks/77"', 1, true)
        and read(G .. "/audiobooks/77/index.json"):find(G:gsub("/", "\\/") .. "\\/audiobooks\\/77\\/c0.aac", 1, true),
        "a book's own settings, an album's and an audiobook's lists say their new places (JSON's \\/ too)")
    check(lfs.attributes(app .. "/settings/docprops_cache.sqlite") == nil and read(app .. "/settings/gzreader-folder.done"):find("root=" .. G .. "\n", 1, true),
        "the cache kept by a book's place is made again; the note says where the GZreader folder is")
    P.app_dir = app
    check(P.root() == G and P.books("old") == G .. "/books" and P.music("old") == G .. "/music" and P.audiobooks("old") == G .. "/audiobooks"
        and P.podcasts("old") == G .. "/podcasts" and P.notes("notes.json", "old") == G .. "/notes/notes.json",
        "from then on GZreader's places are the GZreader folder's, the program staying where it is")
    local again = F.early(app, us)
    check(again == nil and read(app .. "/settings.reader.lua") == rs, "the next start: nothing more (moved already)")
    -- the note without a place (an old Nook's), or its folder gone: the caller's places
    write(app .. "/settings/gzreader-folder.done", "2026-11-20T10:00:00Z\n")
    check(P.movedRoot(app) == nil and P.root() == nil and P.books("old") == "old", "a note that names no folder: the old places")
    write(app .. "/settings/gzreader-folder.done", "root=" .. base .. "/gone\n")
    check(P.movedRoot(app) == nil, "…nor one whose folder isn't there")
    P.app_dir = nil
    -- a move cut short (the battery ran out): finished at the next start
    local base2 = WORK .. "/outside2"
    os.execute("rm -rf '" .. base2 .. "'")
    local us2, app2 = base2 .. "/mnt/us", base2 .. "/var/local/gzreader"
    local G2 = us2 .. "/GZreader"
    write(G2 .. "/books/One.epub", "moved before")
    write(G2 .. "/Two.epub", "not yet")
    write(G2 .. "/audiobooks/5/c0.aac", "half")
    write(G2 .. "/.audiobooks/5/c1.aac", "the rest")
    write(G2 .. "/.audiobooks/6/c0.aac", "another")
    write(G2 .. "/Same.epub", "the top one")
    write(G2 .. "/books/Same.epub", "already there")
    write(app2 .. "/settings/gzreader.lua", 'return { ["library_dir"] = "' .. G2 .. '" }\n')
    F.OUTSIDE = { base2 .. "/var/local/" }
    said = {}
    check(F.early(app2, us2) == G2 and read(G2 .. "/books/One.epub") == "moved before" and read(G2 .. "/books/Two.epub") == "not yet"
        and read(G2 .. "/audiobooks/5/c0.aac") == "half" and read(G2 .. "/audiobooks/5/c1.aac") == "the rest" and read(G2 .. "/audiobooks/6/c0.aac") == "another"
        and lfs.attributes(G2 .. "/.audiobooks") == nil,
        "a move cut short is finished: what moved stays, the rest follows, a folder half moved is put together")
    check(read(G2 .. "/Same.epub") == "the top one" and read(G2 .. "/books/Same.epub") == "already there"
        and table.concat(said, "\n"):find("left as it is (both there)", 1, true) ~= nil and table.concat(said, "\n"):find("(1 left where they were)", 1, true) ~= nil,
        "a book already in both places: neither is overwritten, it's said in the log")
    -- a books' folder of your own isn't taken
    check(F.ownLibrary(us .. "/GZreader", us) and F.ownLibrary(us .. "/documents/gzreader", us) and not F.ownLibrary(us .. "/documents", us)
        and not F.ownLibrary("/elsewhere/GZreader", us) and not F.ownLibrary(nil, us),
        "only a GZreader folder on the drive is taken as the books' folder (never your own folder, nor one elsewhere)")
    local rules = F.rules({ root = G, lib = G, app = app })
    check(F.mapPath(G .. "/books/x.epub", rules, G) == nil and F.mapPath(G .. "/x.epub", rules, G) == G .. "/books/x.epub"
        and F.mapPath(G .. "/.gzsync/k", rules, G) == nil and F.mapPath("/mnt/us/documents/y", rules, G) == nil
        and F.mapPath(G .. "/.music/a", rules, G) == G .. "/music/a" and F.mapPath("./settings/gzreader-drawings/d", rules, G) == G .. "/notes/drawings/d",
        "a saved path: rewritten once (one in the new places is left alone), the sync page's and other folders' untouched")
    F.log = nil
end

print("== no move at start, but for a program kept outside the drive")
do
    local reader = read(REPO .. "/reader.lua")
    check(not reader:find("gzreader_migrate", 1, true) and not reader:find("os.exit(85)", 1, true)
        and read(REPO .. "/plugins/gzreader.koplugin/gzreader_migrate.lua") == nil
        and reader:find('if here:sub(1, 11) ~= "/var/local/" then return end', 1, true)
        and reader:find('local done = io.open(here .. "/settings/gzreader-folder.done", "rb")\n    if done then done:close(); return end', 1, true),
        "reader.lua starts straight away: the books' move is looked at only for a program in /var/local, and only until it's done (no restart)")
    local main = read(REPO .. "/plugins/gzreader.koplugin/main.lua")
    check(main:find('require("gzreader_places").keepKoboOut()', 1, true) and not main:find("announce()", 1, true),
        "a Kobo's exclusion is still checked at start; nothing is announced")
    for _i, f in ipairs({ "/plugins/zenos.koplugin/kindle-launcher/GZreader.sh", "/plugins/gzreader.koplugin/launchers/kindle/extensions/gzreader/bin/start.sh" }) do
        local t = read(REPO .. f)
        check(t:find("APP=/mnt/us/GZreader/app", 1, true) and not t:find("APP=/mnt/us/koreader", 1, true),
            "the launcher starts GZreader/app, with no fallback to KOReader's folder (" .. f:match("[^/]+$") .. ")")
    end
end

print(("places: %d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
