-- gzreader_slimepub.lua (a narrated EPUB's audio moved out of it), run as it runs on a
-- Kindle (its own process), with ffi/archiver stood in for by unzip and Python's zipfile
-- (there's no libarchive here; the emulator runs it with the real one).
--   luajit slim_epub_test.lua <gzreader.koplugin> <work dir>
local PLUGIN = arg[1] or "../../../plugins/gzreader.koplugin"
local WORK = arg[2] or os.tmpname() .. ".d"
os.execute("rm -rf '" .. WORK .. "' && mkdir -p '" .. WORK .. "/audio'")

local pass, fail = 0, 0
local function check(ok, what)
    if ok then pass = pass + 1; print("  ok   " .. what) else fail = fail + 1; print("  FAIL " .. what) end
end
local function read(path) local f = io.open(path, "rb"); local d = f and f:read("*a"); if f then f:close() end; return d end
local function write(path, data) local f = assert(io.open(path, "wb")); f:write(data); f:close() end
local function sh(cmd) local p = io.popen(cmd .. " 2>&1"); local out = p:read("*a"); p:close(); return out end

-- the stand-in archiver, loaded by the script's own process
write(WORK .. "/fake_archiver.lua", [[
local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local Reader = {}
function Reader:new() return setmetatable({}, { __index = self }) end
function Reader:open(path)
    self.path = path
    local p = io.popen("python3 -I -c 'import sys,zipfile\nfor i in zipfile.ZipFile(sys.argv[1]).infolist(): print(i.filename+chr(9)+str(i.file_size))' " .. q(path) .. " 2>/dev/null")
    self.list = {}
    for line in p:lines() do
        local name, size = line:match("^(.-)\t(%d+)$")
        if name then self.list[#self.list + 1] = { path = name, size = tonumber(size), mode = "file" } end
    end
    p:close()
    return #self.list > 0
end
function Reader:iterate() local i = 0; return function() i = i + 1; return self.list[i] end end
function Reader:extractToMemory(name)
    local p = io.popen("unzip -p " .. q(self.path) .. " " .. q(name) .. " 2>/dev/null", "r"); local d = p:read("*a"); p:close(); return d
end
function Reader:extractToPath(name, dest)
    if os.getenv("SLIM_TEST_FULL") then return false end
    return os.execute("unzip -p " .. q(self.path) .. " " .. q(name) .. " > " .. q(dest) .. " 2>/dev/null") == 0
end
function Reader:close() end
local Writer = {}
function Writer:new() return setmetatable({ files = {} }, { __index = self }) end
function Writer:open(path) self.path = path; self.dir = path .. ".d"; os.execute("rm -rf " .. q(self.dir) .. " && mkdir -p " .. q(self.dir)); return true end
function Writer:setZipCompression(m) self.method = m; return true end
function Writer:addFileFromMemory(name, data)
    local n = #self.files + 1
    local f = io.open(self.dir .. "/" .. n, "wb"); f:write(data); f:close()
    self.files[n] = name .. "\t" .. self.method
    return true
end
function Writer:close()
    local f = io.open(self.dir .. "/list", "wb"); f:write(table.concat(self.files, "\n"), "\n"); f:close()
    os.execute("python3 -I -c 'import sys,zipfile\nd=sys.argv[2]\nz=zipfile.ZipFile(sys.argv[1],\"w\")\nfor i,l in enumerate(open(d+\"/list\").read().splitlines(),1):\n  n,m=l.split(chr(9)); z.writestr(n,open(d+\"/\"+str(i),\"rb\").read(),zipfile.ZIP_STORED if m==\"store\" else zipfile.ZIP_DEFLATED)\nz.close()' " .. q(self.path) .. " " .. q(self.dir))
    os.execute("rm -rf " .. q(self.dir))
end
package.preload["ffi/archiver"] = function() return { Reader = Reader, Writer = Writer } end
local script = table.remove(arg, 1)
dofile(script)
]])

-- a narrated EPUB: two chapters, two audio files (one big-ish), a picture
os.execute("python3 -I -c '" .. [[
import sys, zipfile, os
z = zipfile.ZipFile(sys.argv[1], "w")
z.writestr(zipfile.ZipInfo("mimetype"), "application/epub+zip", zipfile.ZIP_STORED)
z.writestr("META-INF/container.xml", "<container/>", zipfile.ZIP_DEFLATED)
z.writestr("OEBPS/content.opf", "<package>" + "x" * 3000 + "</package>", zipfile.ZIP_DEFLATED)
z.writestr("OEBPS/text/ch1.xhtml", "<html>one</html>", zipfile.ZIP_DEFLATED)
z.writestr("OEBPS/audio/ch 1.m4a", bytes(range(256)) * 4000, zipfile.ZIP_STORED)
z.writestr("OEBPS/smil/ch1.smil", "<smil/>", zipfile.ZIP_DEFLATED)
z.writestr("OEBPS/images/cover.jpg", b"\xff\xd8" + b"j" * 5000, zipfile.ZIP_STORED)
z.writestr("OEBPS/audio/ch2.m4a", b"second" * 9000, zipfile.ZIP_STORED)
z.writestr("OEBPS/text/ch2.xhtml", "<html>two</html>", zipfile.ZIP_DEFLATED)
z.close()
]] .. "' '" .. WORK .. "/book.epub'")

local function run(plan_lines, env)
    write(WORK .. "/plan", table.concat(plan_lines, "\n") .. "\n")
    return os.execute((env or "") .. "luajit '" .. WORK .. "/fake_archiver.lua' '" .. PLUGIN .. "/gzreader_slimepub.lua' '" .. WORK .. "/plan' >'" .. WORK .. "/log' 2>&1")
end
local function names(zip)
    return sh("python3 -I -c 'import sys,zipfile\nz=zipfile.ZipFile(sys.argv[1])\nprint(\"|\".join(i.filename+\":\"+str(i.compress_type) for i in z.infolist()))' '" .. zip .. "'"):gsub("%s+$", "")
end

print("a narrated EPUB's audio moved out of it")
local book, out, prog = WORK .. "/book.epub", WORK .. "/book.epub.gz-slim", WORK .. "/progress"
local before = read(book)
local rc = run({ book, out, prog, "OEBPS/audio/ch 1.m4a\t" .. WORK .. "/audio/track-001.m4a", "OEBPS/audio/ch2.m4a\t" .. WORK .. "/audio/track-002.m4a" })
check(rc == 0 and (read(prog) or ""):match("^done 7 2"), "done: 7 files kept, 2 audio files moved (" .. tostring(read(prog)):gsub("%s+$", "") .. ")")
check(read(WORK .. "/audio/track-001.m4a") == string.rep((function() local t = {} for i = 0, 255 do t[#t + 1] = string.char(i) end return table.concat(t) end)(), 4000)
    and read(WORK .. "/audio/track-002.m4a") == string.rep("second", 9000) and read(WORK .. "/audio/track-001.m4a.part") == nil,
    "the audio files copied out whole, each to its place")
check(names(out) == "mimetype:0|META-INF/container.xml:8|OEBPS/content.opf:8|OEBPS/text/ch1.xhtml:8|OEBPS/smil/ch1.smil:8|OEBPS/images/cover.jpg:0|OEBPS/text/ch2.xhtml:8",
    "the new EPUB: everything but the audio, in the same order, mimetype first and stored, a picture stored (" .. names(out) .. ")")
check(sh("unzip -p '" .. out .. "' OEBPS/text/ch2.xhtml") == "<html>two</html>" and #read(out) < 9000 and read(book) == before,
    "its files as they were; a few KB; the book itself untouched")

print("audio that's there already, and what can go wrong")
os.remove(out)
write(WORK .. "/audio/track-002.m4a", "changed by hand, same length?")
rc = run({ book, out, prog, "OEBPS/audio/ch 1.m4a\t" .. WORK .. "/audio/track-001.m4a", "OEBPS/audio/ch2.m4a\t-" })
check(rc == 0 and read(WORK .. "/audio/track-002.m4a") == "changed by hand, same length?" and not names(out):find("m4a", 1, true),
    "\"-\" for a place: not copied (it's there in another form), still left out of the new EPUB")
os.remove(out)
rc = run({ book, out, prog, "OEBPS/audio/nothere.m4a\t" .. WORK .. "/audio/x.m4a" })
check(rc ~= 0 and (read(prog) or ""):match("^failed: the book has no OEBPS/audio/nothere.m4a") and read(out) == nil, "an audio file the book doesn't have: failed, said why, nothing left")
os.remove(WORK .. "/audio/track-001.m4a")
rc = run({ book, out, prog, "OEBPS/audio/ch 1.m4a\t" .. WORK .. "/audio/track-001.m4a" }, "SLIM_TEST_FULL=1 ")
check(rc ~= 0 and (read(prog) or ""):match("^failed: an audio file couldn't be copied out") and read(out) == nil and read(WORK .. "/audio/track-001.m4a") == nil
    and read(WORK .. "/audio/track-001.m4a.part") == nil and read(book) == before, "no room for the copy: failed, no half file, the book untouched")
rc = run({ book, out, prog })
check(rc ~= 0 and (read(prog) or ""):match("^failed: the plan is incomplete"), "a plan without audio: refused")

print(("slim epub: %d passed, %d failed"):format(pass, fail))
os.execute("rm -rf '" .. WORK .. "'")
os.exit(fail == 0 and 0 or 1)
