--[[--
GZreader run from outside the Kindle's drive (an installer that keeps the
program in /var/local/gzreader, as on the owner's Scribe Colorsoft): its
books, music, audiobooks, podcasts and notes moved into the one GZreader
folder on the drive, once, as every other Kindle has them (gzreader_places.lua):

  GZreader/books  GZreader/music  GZreader/audiobooks  GZreader/podcasts  GZreader/notes

Until then such a Kindle used the layout from before 1.35: the books straight
in GZreader/ with Audiobooks/ and Music/ (the players' stand-ins), the
downloads hidden in GZreader/.music, .audiobooks and .podcasts, and Notes in
the program's own settings and cache.

The program stays where it is. From reader.lua, before anything has opened a
file: the books (and their .sdr folders, the stand-ins) and the downloads are
renamed into place (the same drive: no copying, however big), the notes moved
from the program's folder, every saved path to them rewritten (KOReader's
settings, reading history and book settings, GZreader's and ZenOS's own), and
last a note in the program's settings (`DONE`, naming the folder) after which
gzreader_places.lua answers the new places.

Each step can be done again: a move cut short (the battery ran out) is
finished at the next start; a path already rewritten isn't rewritten twice.
Nothing is deleted but caches kept by a book's path, and old folders the move
emptied.

  M.early()   from reader.lua: nothing unless the program is in an OUTSIDE place and not moved yet
  M.run(o)    { home = the drive, app = the program's folder, lib = the books' folder it remembered }
]]

local lfs = require("libs/libkoreader-lfs")

local M = {
    FOLDER = "GZreader",
    -- the note that the move is done: "root=<the GZreader folder>" (gzreader_places.lua reads it)
    DONE = "settings/gzreader-folder.done",
    -- where a program outside the drive is, and the drive then (a Kindle's)
    OUTSIDE = { "/var/local/" },
    DRIVE = "/mnt/us",
    -- names at the top of the old GZreader folder that aren't books: the new folders, and those moved apart
    -- (.gzsync: the sync page's, stays at the top of the GZreader folder)
    NOT_BOOKS = { app = true, books = true, music = true, audiobooks = true, podcasts = true, notes = true,
        [".music"] = true, [".audiobooks"] = true, [".podcasts"] = true, [".gzsync"] = true },
    -- the notes kept in the program's folder: { old place in it, new place in GZreader/notes }
    NOTES = {
        { "settings/gzreader-notes.json", "notes.json" },
        { "settings/gzreader-memos-lacks.json", "memos-lacks.json" },
        { "cache/gzreader-notes", "files" },
        { "settings/gzreader-drawings", "drawings" },
        { "settings/gzreader-planners", "planners" },
        { "settings/gzreader-voice", "voice" },
    },
    MAX_FILE = 8 * 1024 * 1024, -- (a saved file larger than this isn't a settings file: left as it is)
    log = nil, -- function(text): where the steps are told (stderr: crash.log)
}

local function say(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring(select(i, ...)) end
    local text = "GZreader folder: " .. table.concat(parts, " ")
    if M.log then M.log(text) else io.stderr:write(text, "\n") end
end

local function mode(p) return lfs.attributes(p, "mode") end
local function isDir(p) return mode(p) == "directory" end

local function mkdirp(p)
    local acc = p:sub(1, 1) == "/" and "" or "."
    for part in p:gmatch("[^/]+") do
        acc = acc .. "/" .. part
        if not mode(acc) then lfs.mkdir(acc) end
    end
    return isDir(p)
end

local function readFile(p)
    local f = io.open(p, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function writeFile(p, s)
    local tmp = p .. ".gzmove"
    local f = io.open(tmp, "wb")
    if not f then return false end
    local ok = f:write(s)
    f:close()
    if not ok then os.remove(tmp); return false end
    return os.rename(tmp, p) ~= nil
end

--- A file copied (another disk: the program's /var/local to the drive); true when the copy is whole.
function M.copyFile(from, to)
    local f = io.open(from, "rb")
    if not f then return false end
    local tmp = to .. ".gzmove"
    local o = io.open(tmp, "wb")
    if not o then f:close(); return false end
    local ok = true
    while ok do
        local chunk = f:read(65536)
        if not chunk then break end
        ok = o:write(chunk) and true or false
    end
    f:close()
    o:close()
    if not ok or lfs.attributes(tmp, "size") ~= lfs.attributes(from, "size") then os.remove(tmp); return false end
    return os.rename(tmp, to) ~= nil
end

--- `from` to `to`: renamed (the same drive), or copied and the old one removed (another disk). A
--- folder whose place is taken already (a move cut short, an empty folder made before): its
--- insides moved one by one, and the old folder removed when it's empty. True when all of it moved.
function M.move(from, to)
    if not mode(from) then return true end
    if not mode(to) then
        local ok, err = os.rename(from, to)
        if ok then return true end
        if isDir(from) then
            if lfs.mkdir(to) then return M.move(from, to) end
        elseif mode(from) == "file" and M.copyFile(from, to) then
            os.remove(from)
            return true
        end
        say("couldn't move", from, "→", to, tostring(err))
        return false
    end
    if isDir(from) and isDir(to) then
        local all = true
        for name in lfs.dir(from) do
            if name ~= "." and name ~= ".." then
                all = M.move(from .. "/" .. name, to .. "/" .. name) and all
            end
        end
        if all then lfs.rmdir(from) end
        return all
    end
    say("left as it is (both there):", from, to)
    return false
end

--- The rules for a saved path, most particular first: { old prefix, new prefix }.
function M.rules(o)
    local R, L, A = o.root, o.lib, o.app
    local rules = {
        { L .. "/.music", R .. "/music" },
        { L .. "/.audiobooks", R .. "/audiobooks" },
        { L .. "/.podcasts", R .. "/podcasts" },
        { L .. "/.gzsync", R .. "/.gzsync" }, -- (stays at the top: no change when the books were there too)
    }
    for _i, n in ipairs(M.NOTES) do
        rules[#rules + 1] = { A .. "/" .. n[1], R .. "/notes/" .. n[2] }
        rules[#rules + 1] = { "./" .. n[1], R .. "/notes/" .. n[2] }
    end
    rules[#rules + 1] = { L, R .. "/books" }
    return rules
end

--- A saved path, as it is after the move (nil: not one of the moved ones, or no different).
function M.mapPath(s, rules, root)
    -- (already in the new places: as it is, so a file rewritten twice stays right)
    for _i, n in ipairs({ "/books", "/music", "/audiobooks", "/podcasts", "/notes", "/.gzsync" }) do
        local p = root .. n
        if s == p or s:sub(1, #p + 1) == p .. "/" then return nil end
    end
    for _i, r in ipairs(rules) do
        local old, new = r[1], r[2]
        local out
        if s == old then out = new elseif s:sub(1, #old + 1) == old .. "/" then out = new .. s:sub(#old + 1) end
        if out then return out ~= s and out or nil end
    end
    return nil
end

--- The text of a saved file (Lua or JSON), its quoted paths rewritten. The text, how many.
function M.rewriteText(text, rules, root)
    local n = 0
    local out = text:gsub('"([^"\n]*)"', function(str)
        -- (JSON may write / as \/)
        local plain = str:gsub("\\/", "/")
        local new = M.mapPath(plain, rules, root)
        if not new then return nil end
        n = n + 1
        if plain ~= str then new = new:gsub("/", "\\/") end
        return '"' .. new .. '"'
    end)
    return out, n
end

--- Every settings file under `dir` (Lua or JSON, not too big), its paths rewritten.
--- (`sdr`: only inside books' .sdr folders, the books' own files left alone)
local function rewriteTree(dir, rules, root, depth, done, sdr)
    if depth > 4 or not isDir(dir) then return end
    local in_sdr = not sdr or dir:match("%.sdr$") ~= nil
    for name in lfs.dir(dir) do
        if name ~= "." and name ~= ".." then
            local p = dir .. "/" .. name
            local m = mode(p)
            if m == "directory" then
                rewriteTree(p, rules, root, depth + 1, done, sdr)
            elseif m == "file" and in_sdr and (name:match("%.lua$") or name:match("%.json$")) and not name:match("%.old$")
                    and (lfs.attributes(p, "size") or 0) <= M.MAX_FILE then
                local text = readFile(p)
                if text then
                    local new, n = M.rewriteText(text, rules, root)
                    if n > 0 and writeFile(p, new) then
                        done.files = done.files + 1
                        done.paths = done.paths + n
                    end
                end
            end
        end
    end
end
M.rewriteTree = rewriteTree

--- Is `lib` a GZreader folder on the drive `home` (its last part GZreader, any case)?
function M.ownLibrary(lib, home)
    if type(lib) ~= "string" or lib == "" then return false end
    local name = lib:match("([^/]+)$") or ""
    if name:lower() ~= M.FOLDER:lower() then return false end
    return lib:sub(1, #home + 1) == home .. "/"
end

--- The GZreader folder a moved install says it uses (pure but for the file): nil when not moved.
function M.doneRoot(app)
    local text = readFile(app .. "/" .. M.DONE)
    local root = text and text:match("root=([^\n]+)")
    return root and (root:gsub("%s+$", "")) or nil
end

--- The move, from `o` = { home, app, lib }. Returns the GZreader folder, or nil and why.
function M.run(o)
    o.app = o.app:gsub("/+$", "")
    o.root = o.home:gsub("/+$", "") .. "/" .. M.FOLDER
    if M.doneRoot(o.app) then return nil, "moved already" end
    o.lib = (o.lib or o.root):gsub("/+$", "")
    -- (the books' folder GZreader remembered is only taken when it's a GZreader folder on this
    -- drive, e.g. documents/GZreader: never a folder of your own, nor one elsewhere)
    if not M.ownLibrary(o.lib, o.home) then
        if o.lib ~= o.root then say("the remembered books' folder isn't GZreader's own on this drive: left as it is") end
        o.lib = o.root
    end
    say("from", o.lib, "and", o.app, "to", o.root)
    if not mkdirp(o.root .. "/books") then return nil, "couldn't make " .. o.root .. "/books" end
    -- 1. the books (their .sdr folders, the players' Audiobooks and Music stand-ins, the sync page's list…)
    local books, stayed = 0, 0
    if isDir(o.lib) then
        local names = {}
        for name in lfs.dir(o.lib) do
            local skip = name == "." or name == ".." or (o.lib == o.root and M.NOT_BOOKS[name])
            if not skip then names[#names + 1] = name end
        end
        for _i, name in ipairs(names) do
            if M.move(o.lib .. "/" .. name, o.root .. "/books/" .. name) then books = books + 1 else stayed = stayed + 1 end
        end
    end
    -- 2. the downloads, no longer hidden (they're beside the books, not in them)
    M.move(o.lib .. "/.music", o.root .. "/music")
    M.move(o.lib .. "/.audiobooks", o.root .. "/audiobooks")
    M.move(o.lib .. "/.podcasts", o.root .. "/podcasts")
    -- 3. Notes: the notes kept, attachments, drawings waiting to go to Memos, planners, voice notes
    mkdirp(o.root .. "/notes")
    for _i, n in ipairs(M.NOTES) do M.move(o.app .. "/" .. n[1], o.root .. "/notes/" .. n[2]) end
    -- 4. KOReader's book settings kept apart from the books ("in KOReader's folder"): their places follow the books
    local mirror = o.app .. "/docsettings" .. o.lib
    if isDir(mirror) then
        mkdirp(o.app .. "/docsettings" .. o.root .. "/books")
        local names = {}
        for name in lfs.dir(mirror) do
            if name ~= "." and name ~= ".." and not (o.lib == o.root and M.NOT_BOOKS[name]) then names[#names + 1] = name end
        end
        for _i, name in ipairs(names) do M.move(mirror .. "/" .. name, o.app .. "/docsettings" .. o.root .. "/books/" .. name) end
    end
    -- 5. every saved path: KOReader's settings, history and book settings; GZreader's and ZenOS's;
    -- the downloads' own lists (music.json…)
    local rules = M.rules(o)
    local done = { files = 0, paths = 0 }
    for _i, f in ipairs({ o.app .. "/settings.reader.lua", o.app .. "/history.lua" }) do
        local text = readFile(f)
        if text then
            local new, n = M.rewriteText(text, rules, o.root)
            if n > 0 and writeFile(f, new) then done.files, done.paths = done.files + 1, done.paths + n end
        end
    end
    rewriteTree(o.app .. "/settings", rules, o.root, 1, done)
    rewriteTree(o.root .. "/books", rules, o.root, 1, done, true)
    rewriteTree(o.app .. "/docsettings", rules, o.root, 1, done)
    for _i, d in ipairs({ "music", "podcasts", "notes" }) do rewriteTree(o.root .. "/" .. d, rules, o.root, 1, done) end
    -- (an audiobook is thousands of pieces: only the files at the top of each one's folder are its lists)
    if isDir(o.root .. "/audiobooks") then rewriteTree(o.root .. "/audiobooks", rules, o.root, 3, done) end
    -- (caches kept by a book's path: made again)
    for _i, f in ipairs({ "docprops_cache.sqlite", "docprops_cache.sqlite-wal", "docprops_cache.sqlite-shm" }) do
        os.remove(o.app .. "/settings/" .. f)
    end
    -- 6. done: GZreader's places answer the new ones from now on (gzreader_places.lua reads the root here)
    mkdirp(o.app .. "/settings")
    if not writeFile(o.app .. "/" .. M.DONE, "root=" .. o.root .. "\n" .. os.date("!at=%Y-%m-%dT%H:%M:%SZ") .. "\n") then
        return nil, "couldn't write " .. M.DONE
    end
    say(string.format("done: %d books and folders moved (%d left where they were), %d paths in %d files", books, stayed, done.paths, done.files))
    return o.root
end

--- Is `app` a program kept outside the drive (pure)?
function M.outside(app)
    for _i, p in ipairs(M.OUTSIDE) do
        if type(app) == "string" and app:sub(1, #p) == p then return true end
    end
    return false
end

--- From reader.lua: the move, when the program is outside the drive and it isn't done yet.
--- `cwd`, `home`: the tests' (default: the program's folder, the Kindle's drive).
function M.early(cwd, home)
    cwd = (cwd or lfs.currentdir() or ""):gsub("/+$", "")
    home = home or M.DRIVE
    if not M.outside(cwd) or not isDir(home) or M.doneRoot(cwd) then return nil end
    -- (the books' folder GZreader remembers: kept in its state)
    local state = readFile(cwd .. "/settings/gzreader.lua") or ""
    local lib = state:match('%["library_dir"%]%s*=%s*"([^"\n]+)"')
    local ok, res, why = pcall(M.run, { home = home, app = cwd, lib = lib })
    if not ok then say("stopped:", tostring(res)) end
    if ok and not res then say("not moved:", tostring(why)) end
    return ok and res or nil
end

return M
