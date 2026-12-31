--[[--
Narrated EPUBs: a book with its own narration (EPUB 3 "media overlays", the
read-along books BookOrbit can send with their audio, or any EPUB 3 made
that way) plays its narration in the reader, with the sentence being read
highlighted and the pages turning by themselves.

- Quick panel → Read aloud, in a book that has narration: its own
  narration from this page (tap again: stop), instead of the Kindle's voice
  (Settings → Audio → Narrated books chooses). Opening such a book asks
  Read / Read with narration / Listen as audiobook (gzreader_narratedopen.lua).
- The book's SMIL files say which part of which audio file reads which
  sentence (a <par> with a <text src="chapter.xhtml#id"> and an
  <audio src clipBegin clipEnd>). Only those and the book's OPF are read;
  an audio file is copied out of the EPUB the first time it's played, into
  GZreader's cache (settings' cache/gz-narration), and played from there
  with the audiobook player (MP3 narration).
- The cache: a book's audio not played for 60 days is removed, and the
  oldest go first when it's over 2 GB (Narration.prune, at each start).
- BookOrbit leaves the narration out of a book sent to KOReader unless asked
  for the original file (its read-along books); downloading one asks which
  (gzreader_narratedopen.lua). A book without narration is read aloud with
  the Kindle's voice.
]]

local Log = require("gzreader_log")

local Narration = {
    TICK = 0.25,            -- s between looks at where the audio is
    JUMP = 1500,            -- ms: a gap this big between sentences: the player started again there
    KEEP_DAYS = 60,         -- a book's audio not played for this long is removed
    MAX_BYTES = 2 * 1024 * 1024 * 1024, -- the cache's most
    books = {},             -- [epub path] = the book's narration (parsed once a run)
    current = nil,          -- the narration playing (or paused)
}

---------------------------------------------------------------- reading the book (pure)

--- A SMIL clock value in milliseconds: "0:01:02.5", "01:02.5", "12.3s",
--- "500ms", "2min", "1h", "12.345". nil when it isn't one.
function Narration.clock(v)
    if type(v) ~= "string" then return nil end
    v = v:gsub("^%s+", ""):gsub("%s+$", "")
    local h, m, s = v:match("^(%d+):(%d%d):(%d%d%.?%d*)$")
    if h then return math.floor((tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(s)) * 1000 + 0.5) end
    m, s = v:match("^(%d+):(%d%d%.?%d*)$")
    if m then return math.floor((tonumber(m) * 60 + tonumber(s)) * 1000 + 0.5) end
    local n, unit = v:match("^(%d*%.?%d+)%s*(%a*)$")
    n = tonumber(n)
    if not n then return nil end
    local mult = ({ [""] = 1000, s = 1000, ms = 1, min = 60000, h = 3600000 })[unit]
    if not mult then return nil end
    return math.floor(n * mult + 0.5)
end

--- `href` (relative to the file at `from`) as a path in the EPUB: "../"
--- and "./" worked out, the "#fragment" and any %-escapes taken off.
function Narration.resolve(from, href)
    href = (href or ""):gsub("#.*$", ""):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
    if href:sub(1, 1) == "/" then href = href:sub(2) end
    local base = (from or ""):match("^(.*)/[^/]*$") or ""
    local parts = {}
    for p in ((base ~= "" and (base .. "/") or "") .. href):gmatch("[^/]+") do
        if p == ".." then table.remove(parts) elseif p ~= "." then parts[#parts + 1] = p end
    end
    return table.concat(parts, "/")
end

local function attrs(tag)
    local a = {}
    for k, v in tag:gmatch('([%w:_%-]+)%s*=%s*"([^"]*)"') do a[k] = v end
    for k, v in tag:gmatch("([%w:_%-]+)%s*=%s*'([^']*)'") do a[k] = a[k] or v end
    return a
end

-- One attribute of a tag (`name` as a pattern): much quicker than all of them
-- (attrs) for a book's thousands of sentences.
local function tagAttr(tag, name)
    return tag:match("[%s\"']" .. name .. '%s*=%s*"([^"]*)"') or tag:match("[%s\"']" .. name .. "%s*=%s*'([^']*)'")
end

local function unescape(s)
    if not s:find("&", 1, true) then return s end
    return (s:gsub("&amp;", "&"):gsub("&apos;", "'"):gsub("&quot;", '"'):gsub("&lt;", "<"):gsub("&gt;", ">"))
end

--- The OPF's path, from META-INF/container.xml.
function Narration.parseContainer(xml)
    for tag in (xml or ""):gmatch("<[%w:]*rootfile%s[^>]*>") do
        local a = attrs(tag)
        if a["full-path"] then return unescape(a["full-path"]) end
    end
    return nil
end

--- The OPF: the spine, in order, each { href (path in the EPUB), smil (its
--- narration's path, or nil), index (0-based, as crengine counts them) }.
function Narration.parseOpf(xml, opf_path)
    xml = xml or ""
    local items = {}
    for tag in xml:gmatch("<[%w:]*item%s[^>]*>") do
        local a = attrs(tag)
        if a.id and a.href then
            items[a.id] = { href = Narration.resolve(opf_path, unescape(a.href)), type = a["media-type"], overlay = a["media-overlay"] }
            if (a.properties or ""):match("nav") then items._nav = items[a.id].href end
        end
    end
    local spine = {}
    local body = xml:match("<[%w:]*spine[^>]*>(.-)</[%w:]*spine>") or ""
    for tag in body:gmatch("<[%w:]*itemref%s[^>]*>") do
        local a = attrs(tag)
        local it = a.idref and items[a.idref]
        if it then
            local ov = it.overlay and items[it.overlay]
            spine[#spine + 1] = { href = it.href, smil = ov and ov.href or nil, index = #spine }
        end
    end
    spine.nav = items._nav
    return spine
end

--- The contents' titles of an EPUB 3 nav document: { [chapter path] = title }
--- (the first link to each file).
function Narration.parseNav(xml, nav_path)
    local out = {}
    local toc = (xml or ""):match("<[%w:]*nav[^>]-toc.-</[%w:]*nav>") or xml or ""
    for href, text in toc:gmatch('<a[^>]-href%s*=%s*"([^"]+)"[^>]*>(.-)</a>') do
        local file = Narration.resolve(nav_path, unescape(href))
        local title = unescape((text:gsub("<[^>]+>", ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")))
        if out[file] == nil and title ~= "" then out[file] = title end
    end
    return out
end

--- A SMIL file's sentences, in order: { file (the chapter's path), id, audio
--- (path), b, e (ms) }. Nested <seq>s are read through.
function Narration.parseSmil(xml, smil_path)
    local pars = {}
    -- (a chapter's sentences name the same two files: each worked out once)
    local resolved = {}
    local function resolve(src)
        local file = src:match("^[^#]*")
        local r = resolved[file]
        if not r then
            r = Narration.resolve(smil_path, unescape(file))
            resolved[file] = r
        end
        return r
    end
    for par in (xml or ""):gmatch("<[%w:]*par[%s>].-</[%w:]*par>") do
        local text = par:match("<[%w:]*text%s[^>]*>")
        local audio = par:match("<[%w:]*audio%s[^>]*>")
        local tsrc, asrc = text and tagAttr(text, "src"), audio and tagAttr(audio, "src")
        if tsrc and asrc then
            local id = tsrc:match("#(.+)$")
            local b = Narration.clock(tagAttr(audio, "clipBegin") or tagAttr(audio, "clip%-begin") or "0") or 0
            local e = Narration.clock(tagAttr(audio, "clipEnd") or tagAttr(audio, "clip%-end") or "")
            if id then
                pars[#pars + 1] = { file = resolve(tsrc), id = unescape(id), audio = resolve(asrc), b = b, e = e }
            end
        end
    end
    return pars
end

--- Where crengine keeps the element with `id` in the spine's `index`th
--- file: its link form ("#_doc_fragment_<index>_ <id>").
function Narration.linkFor(index, id)
    return "#_doc_fragment_" .. tostring(index) .. "_ " .. tostring(id)
end

--- The book's narration from its parts: { pars (in reading order, each with
--- `index`, the spine's), duration (ms per audio file: its last clip's end) }.
function Narration.build(spine, smils)
    local pars, duration = {}, {}
    local seen = {}
    local by_href = {}
    for _m, t in ipairs(spine) do if by_href[t.href] == nil then by_href[t.href] = t.index end end
    for _i, s in ipairs(spine) do
        if s.smil and smils[s.smil] and not seen[s.smil] then
            seen[s.smil] = true
            for _k, p in ipairs(smils[s.smil]) do
                -- (the spine item the sentence is in: usually this one)
                local index = by_href[p.file]
                if index == nil then index = s.index end
                p.index = index
                pars[#pars + 1] = p
                if p.e then duration[p.audio] = math.max(duration[p.audio] or 0, p.e) end
            end
        end
    end
    -- (a sentence with no end: up to the next one's start in the same file)
    for i, p in ipairs(pars) do
        if not p.e then
            local n = pars[i + 1]
            p.e = (n and n.audio == p.audio and n.b > p.b) and n.b or (p.b + 5000)
        end
    end
    return { pars = pars, duration = duration }
end

--- The sentence playing at `pos` ms of audio `audio`, from `from` on: its
--- index; or nil and the next one's (past the last in this stretch of the
--- audio: another file's turn, or a jump to another place in it).
function Narration.at(pars, from, audio, pos)
    local i = from
    while pars[i] and pars[i].audio == audio do
        if pos < pars[i].e then return i end
        local n = pars[i + 1]
        if not n or n.audio ~= audio or math.abs(n.b - pars[i].e) > Narration.JUMP then return nil, i + 1 end
        i = i + 1
    end
    return nil, i
end

---------------------------------------------------------------- the EPUB

local function Archiver() return require("ffi/archiver") end

local function cacheDirOf(path)
    local dir = Narration.CACHE_DIR or (require("datastorage"):getDataDir() .. "/cache/gz-narration")
    return dir, dir .. "/" .. require("ffi/sha2").md5(path)
end

--- A book's sentences kept on the Kindle once read (sentences.json in the
--- book's folder of the narration cache), so opening it again doesn't read
--- them out of the book again: 5,560 sentences took a Kindle 3 half a minute,
--- its screen frozen, at every open. Kept small: each file's and audio's name
--- once, a sentence as { file, id, audio, begin, end, index }.
Narration.KEPT = "sentences.json"
Narration.KEPT_VERSION = 1

local function bookKey(path)
    local a = require("libs/libkoreader-lfs").attributes(path)
    return a and (tostring(a.size) .. "|" .. tostring(a.modification)) or nil
end

--- `book` as what's kept (a plain table for JSON). Pure.
function Narration.pack(book, key)
    local names, list = {}, {}
    local function n(name)
        if not names[name] then
            list[#list + 1] = name
            names[name] = #list
        end
        return names[name]
    end
    local pars = {}
    for i, p in ipairs(book.pars) do pars[i] = { n(p.file), p.id, n(p.audio), p.b, p.e, p.index } end
    local spine = {}
    for i, sp in ipairs(book.spine or {}) do spine[i] = { sp.href, sp.smil or false, sp.index, sp.title or false } end
    local duration = {}
    for audio, ms in pairs(book.duration or {}) do duration[#duration + 1] = { n(audio), ms } end
    return { v = Narration.KEPT_VERSION, key = key, names = list, pars = pars, spine = spine, nav = book.spine and book.spine.nav or false,
        duration = duration }
end

--- The book from what was kept; nil when it's another version's, another
--- file's (`key`), or not whole. Pure.
function Narration.unpack(kept, key)
    if type(kept) ~= "table" or kept.v ~= Narration.KEPT_VERSION or kept.key ~= key or type(kept.pars) ~= "table"
            or type(kept.names) ~= "table" or #kept.pars == 0 then
        return nil
    end
    local names = kept.names
    local pars = {}
    for i, p in ipairs(kept.pars) do
        local file, audio = names[p[1]], names[p[3]]
        if not (file and audio and type(p[2]) == "string" and tonumber(p[4]) and tonumber(p[5])) then return nil end
        pars[i] = { file = file, id = p[2], audio = audio, b = p[4], e = p[5], index = p[6] }
    end
    local spine = {}
    for i, sp in ipairs(type(kept.spine) == "table" and kept.spine or {}) do
        spine[i] = { href = sp[1], smil = sp[2] or nil, index = sp[3], title = sp[4] or nil }
    end
    spine.nav = kept.nav or nil
    local duration = {}
    for _i, d in ipairs(type(kept.duration) == "table" and kept.duration or {}) do
        if names[d[1]] then duration[names[d[1]]] = d[2] end
    end
    return { pars = pars, duration = duration, spine = spine }
end

local function readKept(path)
    local key = bookKey(path)
    if not key then return nil end
    local book_dir = select(2, cacheDirOf(path))
    local f = io.open(book_dir .. "/" .. Narration.KEPT, "rb")
    if not f then return nil, key end
    local raw = f:read("*a")
    f:close()
    local ok, kept = pcall(require("gzreader_json").decode, raw)
    local book = ok and Narration.unpack(kept, key) or nil
    if book then book.path = path end
    return book, key
end

local function writeKept(book, key)
    if not key then return end
    local lfs = require("libs/libkoreader-lfs")
    local dir, book_dir = cacheDirOf(book.path)
    lfs.mkdir(dir)
    lfs.mkdir(book_dir)
    local ok, raw = pcall(require("gzreader_json").encode, Narration.pack(book, key))
    if not ok or type(raw) ~= "string" then return end
    local tmp = book_dir .. "/" .. Narration.KEPT .. ".part"
    local f = io.open(tmp, "wb")
    if not f then return end
    f:write(raw)
    f:close()
    os.rename(tmp, book_dir .. "/" .. Narration.KEPT)
end

--- The narration of the EPUB at `path`: { pars, duration, path }, or nil.
function Narration.load(path)
    if type(path) ~= "string" or not path:lower():match("%.epub$") then return nil end
    local cached = Narration.books[path]
    if cached ~= nil then return cached or nil end
    -- (read out of this book before: its sentences as kept then)
    local started = os.clock()
    local okk, kept, key = pcall(readKept, path)
    if okk and kept then
        Narration.books[path] = kept
        Log.info("narration: the book has", #kept.pars, "narrated sentences (kept from before, read in",
            string.format("%.1f s)", os.clock() - started))
        return kept
    end
    key = okk and key or nil
    local ok, book = pcall(function()
        local r = Archiver().Reader:new()
        if not r:open(path) then return nil end
        for _e in r:iterate() do end -- (the entries' list: libarchive finds a file by it)
        local function read(name) return name and r:extractToMemory(name) or nil end
        local opf = Narration.parseContainer(read("META-INF/container.xml"))
        local spine = opf and Narration.parseOpf(read(opf), opf) or {}
        local titles = spine.nav and Narration.parseNav(read(spine.nav), spine.nav) or {}
        for _i, s in ipairs(spine) do s.title = titles[s.href] end
        local smils, any = {}, false
        for _i, s in ipairs(spine) do
            if s.smil and not smils[s.smil] then
                smils[s.smil] = Narration.parseSmil(read(s.smil), s.smil)
                any = any or #smils[s.smil] > 0
            end
        end
        r:close()
        if not any then return nil end
        local b = Narration.build(spine, smils)
        b.path = path
        b.spine = spine
        return b
    end)
    if not ok then Log.warn("narration: the book couldn't be read:", tostring(book)) end
    book = ok and book or nil
    Narration.books[path] = book or false
    if book then
        Log.info("narration: the book has", #book.pars, "narrated sentences (read out of the book in", string.format("%.1f s CPU)", os.clock() - started))
        pcall(writeKept, book, key)
    end
    return book
end

--- The files in the zip at `path`: { [name] = its size unpacked }, from the
--- zip's list of files alone (a few KB read, whatever the book's size); nil
--- when it can't be read. Kept while the file's size and date stay.
function Narration.zipNames(path)
    local lfs = require("libs/libkoreader-lfs")
    local attr = type(path) == "string" and lfs.attributes(path) or nil
    if not attr or attr.mode ~= "file" then return nil end
    local key = path .. "|" .. tostring(attr.size) .. "|" .. tostring(attr.modification)
    Narration.listed = Narration.listed or {}
    if Narration.listed.key == key then return Narration.listed.names end
    local f = io.open(path, "rb")
    if not f then return nil end
    local names = nil
    pcall(function()
        local size = attr.size
        local tail = math.min(size, 66000)
        f:seek("set", size - tail)
        local data = f:read(tail) or ""
        local at = nil
        local i = #data - 21
        while i >= 1 do
            if data:sub(i, i + 3) == "PK\5\6" then at = i; break end
            i = i - 1
        end
        if not at then return end
        local function u16(str, o) local a, b = str:byte(o, o + 1); return a + b * 256 end
        local function u32(str, o) local a, b, c, d = str:byte(o, o + 3); return a + b * 256 + c * 65536 + d * 16777216 end
        local count, cd_size, cd_at = u16(data, at + 10), u32(data, at + 12), u32(data, at + 16)
        if cd_size > 8 * 1024 * 1024 then return end
        f:seek("set", cd_at)
        local cd = f:read(cd_size) or ""
        local o = 1
        names = {}
        for _n = 1, count do
            if cd:sub(o, o + 3) ~= "PK\1\2" then break end
            local nlen, elen, clen = u16(cd, o + 28), u16(cd, o + 30), u16(cd, o + 32)
            names[cd:sub(o + 46, o + 45 + nlen)] = u32(cd, o + 24)
            o = o + 46 + nlen + elen + clen
        end
    end)
    f:close()
    Narration.listed = { key = key, names = names } -- (the last book's: one at a time)
    return names
end

--- Whether the EPUB at `path` has narration, from its zip's list of files
--- alone (a .smil file in it): a few KB read, whatever the book's size. nil
--- when it can't be told.
function Narration.quickCheck(path)
    if type(path) ~= "string" or not path:lower():match("%.epub$") then return false end
    local lfs = require("libs/libkoreader-lfs")
    local attr = lfs.attributes(path)
    if not attr or attr.mode ~= "file" then return false end
    local key = path .. "|" .. tostring(attr.size) .. "|" .. tostring(attr.modification)
    Narration.checked = Narration.checked or {}
    if Narration.checked[key] ~= nil then return Narration.checked[key] end
    local names = Narration.zipNames(path)
    local yes = nil
    if names then
        yes = false
        for name in pairs(names) do
            if name:lower():match("%.smil$") then yes = true; break end
        end
    end
    Narration.checked[key] = yes
    return yes
end

--- The book open in `ui` has narration.
function Narration.available(ui)
    local doc = ui and ui.document
    if not doc or not doc.file or (doc.info and doc.info.has_pages) then return false end
    local cached = Narration.books[doc.file]
    if cached ~= nil then return cached ~= false end
    return Narration.quickCheck(doc.file) == true
end

---------------------------------------------------------------- the cache

function Narration.cacheDir()
    if Narration.CACHE_DIR then return Narration.CACHE_DIR end -- (tests)
    return require("datastorage"):getDataDir() .. "/cache/gz-narration"
end

local function bookDir(path)
    local md5 = require("ffi/sha2").md5
    return Narration.cacheDir() .. "/" .. md5(path)
end

--- The audio file `audio` (a path in the EPUB) on disk, copied out the
--- first time; nil when it can't be.
function Narration.audioFile(book, audio, cached_only)
    local lfs = require("libs/libkoreader-lfs")
    -- (the book made into an audiobook already has it: gzreader_narratedopen.lua)
    local okl, there = pcall(function() return require("gzreader_narratedopen").copiedAudio(book.path, audio) end)
    if okl and there then return there end
    local dir = bookDir(book.path)
    local name = audio:gsub("[^%w%._%-]", "_")
    local out = dir .. "/" .. name
    -- (converted for a Kindle 3, the file itself is gone and its AAC chunks are beside where it
    -- was: that's there too, or the whole M4A was copied out of the book again at every start)
    if lfs.attributes(out, "mode") ~= "file" and lfs.attributes(out .. ".chunks/index.json", "mode") ~= "file" then
        if cached_only then return nil end
        lfs.mkdir(Narration.cacheDir())
        lfs.mkdir(dir)
        local tmp = out .. ".part"
        local ok, done = pcall(function()
            local r = Archiver().Reader:new()
            if not r:open(book.path) then return false end
            for _e in r:iterate() do end
            local res = r:extractToPath(audio, tmp)
            r:close()
            local expected = (Narration.zipNames(book.path) or {})[audio]
            return res and (not expected or lfs.attributes(tmp, "size") == expected) and os.rename(tmp, out)
        end)
        if not ok or not done or lfs.attributes(out, "mode") ~= "file" then
            Log.warn("narration: the audio couldn't be copied out of the book:", tostring(done))
            os.remove(tmp)
            return nil
        end
        Log.info("narration: audio copied out of the book,", lfs.attributes(out, "size"), "bytes")
    end
    -- (played now: kept another 60 days)
    local f = io.open(dir .. "/.used", "w")
    if f then f:write(tostring(os.time())); f:close() end
    return out
end

--- The narration's copy of a book's audio removed (the audiobook made from
--- the book has its own, which the narration then plays).
function Narration.forgetCopy(path)
    local lfs = require("libs/libkoreader-lfs")
    local dir = bookDir(path)
    if lfs.attributes(dir, "mode") ~= "directory" then return false end
    for file in lfs.dir(dir) do
        -- (its sentences stay: they're the book's, not the audio's)
        if file ~= "." and file ~= ".." and file ~= Narration.KEPT then os.remove(dir .. "/" .. file) end
    end
    lfs.rmdir(dir)
    return true
end

--- The cache trimmed: books not played for KEEP_DAYS removed, then the
--- oldest until it's under MAX_BYTES. Returns how many books' audio went.
function Narration.prune(now)
    local lfs = require("libs/libkoreader-lfs")
    now = now or os.time()
    local root = Narration.cacheDir()
    if lfs.attributes(root, "mode") ~= "directory" then return 0 end
    local books, total = {}, 0
    for name in lfs.dir(root) do
        local dir = root .. "/" .. name
        if name:sub(1, 1) ~= "." and lfs.attributes(dir, "mode") == "directory" then
            local f = io.open(dir .. "/.used")
            local used = f and tonumber(f:read("*a")) or (lfs.attributes(dir, "modification") or now)
            if f then f:close() end
            local size = 0
            for file in lfs.dir(dir) do
                if file ~= "." and file ~= ".." then size = size + (lfs.attributes(dir .. "/" .. file, "size") or 0) end
            end
            books[#books + 1] = { dir = dir, used = used, size = size }
            total = total + size
        end
    end
    table.sort(books, function(a, b) return a.used < b.used end)
    local gone = 0
    local function remove(b)
        for file in lfs.dir(b.dir) do
            if file ~= "." and file ~= ".." then os.remove(b.dir .. "/" .. file) end
        end
        lfs.rmdir(b.dir)
        total = total - b.size
        gone = gone + 1
    end
    for _i, b in ipairs(books) do
        if now - b.used > Narration.KEEP_DAYS * 86400 then remove(b); b.gone = true end
    end
    for _i, b in ipairs(books) do
        if total <= Narration.MAX_BYTES then break end
        if not b.gone then remove(b) end
    end
    if gone > 0 then Log.info("narration: audio of", gone, "books removed from the cache") end
    return gone
end

---------------------------------------------------------------- playing

local function now() return require("ui/time").to_s(require("ui/time").now()) end
local function UIManager() return require("ui/uimanager") end
local function Engine() return require("gzreader_audioengine") end

local Player = {}
Player.__index = Player

--- The element of sentence `p` in the book: its xpointer, or nil.
function Player:xpOf(p)
    if p.xp ~= nil then return p.xp or nil end
    local doc = self.ui.document
    local link = Narration.linkFor(p.index, p.id)
    local ok, xp = pcall(function()
        if not doc:isXPointerInDocument(link) then return nil end
        return doc:getNormalizedXPointer(link)
    end)
    p.xp = ok and xp or false
    return p.xp or nil
end

--- The first sentence on the page shown (or after it).
function Player:firstOnPage()
    local doc = self.ui.document
    local page_xp = doc:getXPointer()
    local frag = tonumber(tostring(page_xp):match("DocFragment%[(%d+)%]"))
    for i, p in ipairs(self.book.pars) do
        if not frag or p.index >= frag - 1 then
            local xp = self:xpOf(p)
            if xp then
                if doc:isXPointerInCurrentPage(xp) then return i end
                local okc, c = pcall(doc.compareXPointers, doc, page_xp, xp)
                if okc and c and c > 0 then return i end
            end
        end
    end
    return 1
end

function Player:highlight(p)
    -- (the place, for the audiobook made from the book: gzreader_narratedopen.lua)
    pcall(function() require("gzreader_narratedopen").noteSentence(self.book.path, self.i) end)
    local doc = self.ui.document
    local xp = self:xpOf(p)
    if not xp then return end
    local text = doc:getTextFromXPointer(xp) or ""
    -- (the sentence's own text: its element's first text, to the length of all of it)
    local xp1 = xp .. "/text()." .. tostring(#require("util").splitToChars(text))
    if not doc:isXPointerInDocument(xp1) then xp1 = xp end
    pcall(doc.getTextFromXPointers, doc, xp .. "/text().0", xp1, true)
    -- (pages turn with the narration)
    for _i = 1, 3 do
        if doc:isXPointerInCurrentPage(xp) then break end
        self.ui:handleEvent(require("ui/event"):new("GotoViewRel", 1))
    end
    if not doc:isXPointerInCurrentPage(xp) then self.ui:handleEvent(require("ui/event"):new("GotoXPointer", xp, xp)) end
    UIManager():setDirty(self.ui.dialog, "ui")
end

function Player:clearHighlight()
    pcall(self.ui.document.clearSelection, self.ui.document)
    UIManager():setDirty(self.ui.dialog, "ui")
end

--- Start the audio at sentence i. False when it can't play.
--- Whether this Kindle plays `file` only once it's converted: an M4A/M4B/MP4
--- (as BookOrbit's read-along books have) on a Kindle with no player for
--- those (a Kindle 3 or DX: they decode AAC but can't open MP4 files; the
--- audio test finds players for "mp3" and "aac" only).
function Narration.needsConversion(file)
    local E = Engine()
    return E.format(file) == "m4a" and E.chosen("m4a") == nil
end

--- The converted audio of `file` (gzreader_audiobook.lua's chunks beside it),
--- as a source for the player; nil while it isn't converted.
function Narration.convertedSource(file, offset_ms)
    local dir, name = tostring(file):match("^(.*)/([^/]+)$")
    if not dir then return nil end
    local ok, chunks = pcall(function() return require("gzreader_audiobook").readChunks(dir, { file = name }) end)
    if not ok or not chunks then return nil end
    return { kind = "chunks", dir = dir .. "/" .. chunks.dir, starts = chunks.starts, offset_ms = offset_ms }
end

function Player:startAt(i)
    local p = self.book.pars[i]
    if not p then return false end
    local file = Narration.audioFile(self.book, p.audio, true)
    if not file then return false, "copy" end
    local E = Engine()
    local fmt = E.format(file)
    local src
    if Narration.needsConversion(file) then
        -- (an MP4 file on a Kindle 3: its AAC, converted once, as the audiobook player does)
        fmt = "aac"
        src = Narration.convertedSource(file, p.b)
        if not src and E.chosen(fmt) then
            self.unconverted = true
            return false
        end
    end
    local pl = E.chosen(fmt)
    if not pl then
        self.missing = fmt
        return false
    end
    local lfs = require("libs/libkoreader-lfs")
    src = src or { kind = "file", path = file, offset_ms = p.b, size = lfs.attributes(file, "size"),
        duration_ms = self.book.duration[p.audio] }
    local Music = package.loaded["gzreader_music"]
    if Music then pcall(Music.pauseAll) end
    local started = select(2, E.play(pl, src, "narration"))
    self.audio, self.base, self.t0 = p.audio, started or p.b, now()
    self.i = i
    self:highlight(p)
    return true
end

--- Where the audio is (ms in its file).
function Player:pos()
    if self.paused_at then return self.base + (self.paused_at - self.t0) * 1000 end
    return self.base + (now() - self.t0) * 1000
end

function Player:tick()
    if not self.playing or self.paused_at then return end
    local i, next_i = Narration.at(self.book.pars, self.i, self.audio, self:pos())
    if i then
        if i ~= self.i then self.i = i; self:highlight(self.book.pars[i]) end
    elseif next_i and self.book.pars[next_i] then
        -- another audio file, or a jump in the audio: start again there
        local started, why = self:startAt(next_i)
        if not started then
            if why == "copy" then return Narration.play(self.ui, next_i) end
            local unconverted = self.unconverted
            self:stop(unconverted and "the next audio is converted first" or "the next audio couldn't be played")
            -- (a Kindle 3 and the next chapter's M4A: converted, then on from that sentence)
            if unconverted then Narration.convert(self.ui, self.book, self.book.pars[next_i].audio, next_i) end
            return
        end
    else
        return self:stop("the end of the narration")
    end
    if not Engine().running() and self.playing and not self.paused_at then
        -- (the player stopped by itself before the sentence's end: on with the next)
        local n = self.book.pars[self.i + 1]
        if n then
            local started, why = self:startAt(self.i + 1)
            if why == "copy" then return Narration.play(self.ui, self.i + 1) end
            if not started then return self:stop("the player stopped") end
        else
            return self:stop("the end of the narration")
        end
    end
    UIManager():scheduleIn(Narration.TICK, self.ticker)
end

function Player:pause()
    if not self.playing or self.paused_at then return end
    self.paused_at = now()
    Engine().stop() -- (stopped, its place kept: the Kindle 3's sound comes back from that)
    Log.info("narration: paused")
end

function Player:resume()
    if not self.paused_at then return end
    local i = self.i
    self.paused_at = nil
    self:startAt(i)
    UIManager():scheduleIn(Narration.TICK, self.ticker)
    Log.info("narration: resumed")
end

function Player:stop(why)
    if not self.playing then return end
    self.playing = false
    UIManager():unschedule(self.ticker)
    Engine().stop()
    self:clearHighlight()
    pcall(function() require("gzreader_awake").release("narration") end)
    if Narration.current == self then Narration.current = nil end
    Log.info("narration: stopped", why and ("(" .. why .. ")") or "")
end

--- Play the narration of the book open in `ui` from the page shown (or from
--- sentence `from`).
local function playPrepared(ui, book, from)
    local self = setmetatable({ ui = ui, book = book, playing = true }, Player)
    self.ticker = function() self:tick() end
    local i = from or self:firstOnPage()
    local started, why = self:startAt(i)
    if not started then
        self.playing = false
        if why == "copy" then return false, "copy", i end
        if self.unconverted then
            -- (once per audio file: then it plays, from here)
            Narration.convert(ui, book, book.pars[i].audio, from)
            return false, "converting"
        end
        return false, self.missing and "player" or "audio", self.missing
    end
    Narration.current = self
    pcall(function()
        require("gzreader_awake").hold("narration", { what = "narration", still = function() return Narration.current == self end })
    end)
    UIManager():scheduleIn(Narration.TICK, self.ticker)
    Log.info("narration: playing from sentence", i, "of", #book.pars)
    return true
end

-- Only touch a reader's document and the audio engine on the UI thread.
-- A close or a new request invalidates the callback, even for the same path.
function Narration.stop(why)
    Narration.pending = nil
    if Narration.current then Narration.current:stop(why) end
end

function Narration.withBook(ui, ready, autoplay)
    local doc = ui.document
    local path = doc.file
    if Narration.books[path] ~= nil then return ready(Narration.books[path] or nil) end
    local request = { ui = ui, autoplay = autoplay }
    Narration.pending = request
    require("gzreader_narrationwork").run(path, function()
        local book = Narration.load(path)
        return book and Narration.pack(book, bookKey(path))
    end, function(packed)
        if Narration.pending ~= request then return end
        Narration.pending = nil
        if ui.document ~= doc or doc.file ~= path then return end
        local book = Narration.unpack(packed, bookKey(path))
        if book then book.path = path; Narration.books[path] = book end
        ready(book)
    end, function() return Narration.pending == request end)
end

function Narration.play(ui, from)
    local doc = ui and ui.document
    local path = doc and doc.file
    if not path then return false, "none" end
    Narration.stop("started again")
    local queued, ok, why, fmt = false, true
    local function finish(played, reason, format)
        ok, why, fmt = played, reason, format
        if queued and not played and reason ~= "converting" then Narration.couldnt(reason, format) end
    end
    Narration.withBook(ui, function(book)
        if not book then return finish(false, "none") end
        pcall(Narration.prune)
        local started, reason, value = playPrepared(ui, book, from)
        if reason ~= "copy" then return finish(started, reason, value) end
        local request = { ui = ui, autoplay = true }
        Narration.pending = request
        require("gzreader_narrationwork").run(path, function()
            return Narration.audioFile(book, book.pars[value].audio)
        end, function(file)
            if Narration.pending ~= request then return end
            Narration.pending = nil
            if ui.document ~= doc or doc.file ~= path then return end
            if not file then return finish(false, "audio") end
            finish(playPrepared(ui, book, value))
        end, function() return Narration.pending == request end)
    end, true)
    queued = true
    return ok, why, fmt
end

--- One of the book's audio files converted for this Kindle (an M4A into AAC,
--- with the audiobook player's progress window: "Preparing … for the
--- Kindle…", once per file: a book's chapters are converted as the narration
--- comes to them, not the whole book before it starts), then the narration
--- played: from sentence `from`, or the page shown. A Kindle 3 said "No
--- player has been found for M4A audio" instead, whatever the audio test had
--- found.
function Narration.convert(ui, book, audio, from)
    if Narration.converting then return false end
    local Audiobook = require("gzreader_audiobook")
    local file = Narration.audioFile(book, audio, true)
    local dir, name = tostring(file or ""):match("^(.*)/([^/]+)$")
    if not dir or not Narration.needsConversion(file) then return false end
    local tracks = { { file = name } }
    local title = ui and ui.doc_props and ui.doc_props.display_title or (book.path or ""):match("([^/]+)%.[^.]+$") or ""
    Narration.converting = true
    Log.info("narration: converting an audio file for this Kindle,", require("libs/libkoreader-lfs").attributes(file, "size") or "?", "bytes")
    Audiobook.prepare(dir, tracks, title, function(ok, err)
        Narration.converting = nil
        if not ok then
            Log.warn("narration: the audio couldn't be converted:", tostring(err))
            local _ = require("gettext")
            UIManager():show(require("ui/widget/infomessage"):new{ text = _("The narration couldn't be prepared for this Kindle. Send the diagnostic log (Settings → Privacy and diagnostics) so this can be fixed.") })
            return
        end
        -- (still in that book: play, from the page shown now)
        if ui and ui.document then
            local played, why, fmt = Narration.play(ui, from)
            if not played and why ~= "converting" then Narration.couldnt(why, fmt) end
        end
    end)
    return true
end

---------------------------------------------------------------- read aloud

--- Narrated books are read aloud with their own narration (the default), or
--- with the Kindle's voice (Settings → Audio → Narrated books).
Narration.VOICE = "gzreader_narrated_voice"
Narration.OPEN = "gzreader_narrated_open" -- "read": open without asking (gzreader_narratedopen.lua)
function Narration.useNarration(settings)
    settings = settings or G_reader_settings
    return settings:readSetting(Narration.VOICE) ~= "kindle"
end

--- The narration, when the quick panel's Read aloud is for it here (a narrated
--- book, a Kindle with sound, narration chosen): true.
function Narration.forReadAloud(ui)
    local ok, Touch = pcall(require, "gzreader_touch")
    if not (ok and Touch.player()) or not Narration.useNarration() then return false end
    return Narration.available(ui)
end

local function couldnt(why, fmt)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local text = why == "player" and T(_("No player has been found for %1 audio on this Kindle yet: run Settings → Audio → Test audiobook playback first."), (fmt or "?"):upper())
        or _("The narration couldn't be played (its audio couldn't be copied out of the book).")
    UIManager():show(require("ui/widget/infomessage"):new{ text = text })
end
Narration.couldnt = couldnt

--- Read aloud's tap in a narrated book: the narration from this page, or stopped.
function Narration.toggle(ui)
    if Narration.pending and Narration.pending.autoplay and Narration.pending.ui == ui then
        Narration.stop("cancelled while preparing")
        pcall(function() require("gzreader_readsleep").stoppedByYou() end)
        return false
    end
    local cur = Narration.current
    if cur and cur.playing and cur.ui == ui then
        cur:stop("stopped by you")
        pcall(function() require("gzreader_readsleep").stoppedByYou() end) -- (its sleep timer goes with it)
        return false
    end
    local ok, why, fmt = Narration.play(ui)
    -- ("converting": its own window says so, and it plays when that's done)
    if not ok and why ~= "converting" then couldnt(why, fmt) end
    return ok
end

--- Whether the narration is playing in `ui`.
function Narration.playingIn(ui)
    if Narration.pending and Narration.pending.autoplay and Narration.pending.ui == ui then return true end
    local cur = Narration.current
    return cur ~= nil and cur.playing == true and cur.ui == ui
end

--- Settings → Audio: its row.
function Narration.settingsItem()
    local _ = require("gettext")
    local T = require("ffi/util").template
    local function name()
        if Narration.useNarration() then return _("their own narration") end
        return _("the Kindle's voice")
    end
    local function ask() return G_reader_settings:readSetting(Narration.OPEN) ~= "read" end
    return {
        text_func = function() return T(_("Narrated books: %1"), name()) end,
        help_text = _("A book with its own narration (an EPUB 3 read-along book, such as BookOrbit's) is read aloud with that narration, the sentence being read highlighted; or with the Kindle's voice, as other books are."),
        sub_item_table = {
            { text = _("Read aloud with their own narration"), radio = true,
              checked_func = function() return Narration.useNarration() end,
              callback = function() G_reader_settings:delSetting(Narration.VOICE) end },
            { text = _("Read aloud with the Kindle's voice"), radio = true,
              checked_func = function() return not Narration.useNarration() end,
              callback = function() G_reader_settings:saveSetting(Narration.VOICE, "kindle") end, separator = true },
            { text = _("Ask how to open them (read, with narration, or listen)"),
              checked_func = ask,
              callback = function()
                  if ask() then G_reader_settings:saveSetting(Narration.OPEN, "read") else G_reader_settings:delSetting(Narration.OPEN) end
              end },
        },
    }
end

return Narration
