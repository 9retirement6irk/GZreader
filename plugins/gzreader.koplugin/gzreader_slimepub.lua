--[[--
A narrated EPUB's audio moved out of it (run as its own small LuaJIT process at
the lowest priority, as gzreader_mp4.lua is: not in a fork of KOReader, whose
memory a Kindle 3 can't afford to copy).

    ./luajit plugins/gzreader.koplugin/gzreader_slimepub.lua <plan file>

The plan (written by gzreader_narratedopen.lua's Open.startSlim), a line each:

    <the EPUB>
    <the EPUB without its audio, to write>
    <the progress file>
    <an audio file's name in the EPUB> TAB <where its copy goes>     (one or more)

1. Each audio file named is copied out of the EPUB to its place (to <place>.part,
   then renamed; one already there at its full size is left; "-" for a place:
   it's there already in another form, only left out of the new EPUB).
2. Every other file of the EPUB is written to the new EPUB in the same order,
   mimetype first and stored, as an EPUB wants.
3. The new EPUB is read back: every file it should have, at its size.

The progress file gets "<bytes done> <bytes in all>" as it goes, and at the end
"done <files kept> <audio files moved>" or "failed: <why>". The EPUB itself is
not touched: the caller swaps the new one in (Open.finishSlim).
]]

local plan_path = arg and arg[1]
if not plan_path then
    io.stderr:write("usage: gzreader_slimepub.lua <plan file>\n")
    os.exit(2)
end

-- (KOReader's own libraries: libarchive through ffi/archiver)
pcall(require, "setupkoenv")
local Archiver = require("ffi/archiver")

local function lines(path)
    local out = {}
    local f = assert(io.open(path, "rb"))
    for line in f:lines() do out[#out + 1] = (line:gsub("\r$", "")) end
    f:close()
    return out
end

local plan = lines(plan_path)
local epub, out, progress = plan[1], plan[2], plan[3]
local audio, order = {}, {}
for i = 4, #plan do
    local name, dest = plan[i]:match("^([^\t]+)\t(.+)$")
    if name then
        audio[name] = dest
        order[#order + 1] = name
    end
end

local function say(text)
    local f = io.open(progress .. ".tmp", "wb")
    if not f then return end
    f:write(text, "\n")
    f:close()
    os.rename(progress .. ".tmp", progress)
end

local function fail(why)
    say("failed: " .. tostring(why))
    os.remove(out)
    os.exit(1)
end

local function size_of(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local n = f:seek("end")
    f:close()
    return n
end

if not (epub and out and progress and #order > 0) then fail("the plan is incomplete") end

local r = Archiver.Reader:new()
if not r:open(epub) then fail("the book couldn't be opened") end
local entries, total = {}, 0
for e in r:iterate() do
    if e.mode == "file" then
        local n = tonumber(e.size) or 0
        entries[#entries + 1] = { path = e.path, size = n }
        total = total + n
    end
end
local done = 0
say(done .. " " .. total)

-- 1. the audio out
local sizes = {}
for _i, e in ipairs(entries) do sizes[e.path] = e.size end
for _i, name in ipairs(order) do
    local dest = audio[name]
    if not sizes[name] then fail("the book has no " .. name) end
    if dest ~= "-" and size_of(dest) ~= sizes[name] then
        os.remove(dest .. ".part")
        if not r:extractToPath(name, dest .. ".part") or size_of(dest .. ".part") ~= sizes[name] then
            os.remove(dest .. ".part")
            fail("an audio file couldn't be copied out (is the Kindle full?)")
        end
        if not os.rename(dest .. ".part", dest) then fail("an audio file couldn't be put in place") end
    end
    done = done + sizes[name]
    say(done .. " " .. total)
end

-- 2. the book without it
local w = Archiver.Writer:new()
if not w:open(out, "epub") then fail("the new book couldn't be started") end
local kept = {}
local function add(e, stored)
    local data = r:extractToMemory(e.path)
    if type(data) ~= "string" or #data ~= e.size then fail("a file of the book couldn't be read: " .. e.path) end
    if not w:setZipCompression(stored and "store" or "deflate") then fail("the new book couldn't be written") end
    if not w:addFileFromMemory(e.path, data) then fail("the new book couldn't be written (is the Kindle full?)") end
    kept[#kept + 1] = e
    done = done + e.size
end
for _i, e in ipairs(entries) do if e.path == "mimetype" then add(e, true) end end
for i, e in ipairs(entries) do
    if e.path ~= "mimetype" and not audio[e.path] then
        -- (pictures and fonts are packed already: stored as they are)
        local packed = e.path:lower():match("%.(%w+)$")
        packed = packed == "jpg" or packed == "jpeg" or packed == "png" or packed == "gif" or packed == "webp"
        add(e, packed)
        if i % 20 == 0 then say(done .. " " .. total) end
    end
end
w:close()
r:close()

-- 3. read back
local check = Archiver.Reader:new()
if not check:open(out) then fail("the new book can't be opened") end
local have = {}
for e in check:iterate() do if e.mode == "file" then have[e.path] = tonumber(e.size) or 0 end end
check:close()
for _i, e in ipairs(kept) do
    if have[e.path] ~= e.size then fail("the new book is missing " .. e.path) end
end
for name in pairs(audio) do
    if have[name] then fail("the new book still has " .. name) end
end

say(string.format("done %d %d", #kept, #order))
os.exit(0)
