--[[--
GZreader's root filesystem guard (Kindles).

Newer Kindles check their root filesystem at every start (dm-verity): a changed
system file can keep the Kindle from starting. GZreader's own code never writes
there; this guard is the second lock, for code that isn't GZreader's own (an
upstream merge, a plugin copied into GZreader/app/plugins, a patch): from the
moment GZreader starts, the ways Lua code changes files refuse anything on the
root filesystem.

Refused, with an error result as if the file system had said no:
  io.open for writing, os.remove, os.rename, and lfs mkdir / rmdir / link / touch,
    when the path (symlinks followed) is on the root filesystem;
  os.execute and io.popen, when the command remounts the root filesystem
    (mntroot rw, mount -o remount,rw /) or names a root path as the target of a
    redirection or of rm, mv, cp, ln, mkdir, chmod, chown, touch, tee, sed -i, dd of=…

"On the root filesystem": the path is under a system folder (Guard.SYSTEM: /etc,
/usr, /opt, /lib, /bin, /sbin, /app…; not /root or /home, where a test tree may live), or, while "/" is mounted read-only (as it is
on every Kindle that checks it), the mount the path lives on is "/" by the Kindle's
own /proc/mounts (the drive, /var/local and /tmp are mounts of their own). /dev,
/proc and /sys are never refused.

What it can't see: files changed through C calls (FFI), and what a shell script
does once it runs (a command is judged by its text). So it's a guard against
mistakes, not a sandbox; the rule that GZreader's code doesn't write there stays.

It also looks at how "/" is mounted, at start and whenever it refuses something,
and says so in the log when it's read-write (it doesn't remount it).

Only on a Kindle (a /mnt/us or /mnt/base-us mount and Amazon's version file);
install{ force = true } elsewhere (tests, the emulator).
]]

-- luacheck: globals io os
local ffi = require("ffi")

local Guard = {
    active = false, denied = 0, recent = {},
    SYSTEM = { "/etc", "/usr", "/opt", "/lib", "/lib64", "/bin", "/sbin", "/app", "/boot", "/chroot" },
    NEVER = { "/dev", "/proc", "/sys" }, -- devices and kernel controls, not files of the system
    MOUNTS_FOR = 30, -- seconds a reading of /proc/mounts is used
    MESSAGE = "GZreader doesn't change the Kindle's system files",
    EROFS = 30,
}
local orig = {}
Guard.orig = orig

pcall(ffi.cdef, [[
char *gz_rg_realpath(const char *path, char *resolved) __asm__("realpath");
char *gz_rg_getcwd(char *buf, size_t size) __asm__("getcwd");
void gz_rg_free(void *ptr) __asm__("free");
]])

---------------------------------------------------------------- where a path is

local function cwd()
    if Guard.opts and Guard.opts.cwd then return Guard.opts.cwd() end
    local buf = ffi.new("char[?]", 4096)
    local ok, got = pcall(function() return ffi.C.gz_rg_getcwd(buf, 4096) end)
    if ok and got ~= nil then return ffi.string(buf) end
    return "/"
end

--- "a/./b/../c" made plain and absolute (pure but for the current folder).
function Guard.plain(path)
    path = tostring(path or "")
    if path:sub(1, 1) ~= "/" then path = cwd() .. "/" .. path end
    local parts = {}
    for part in path:gmatch("[^/]+") do
        if part == ".." then parts[#parts] = nil
        elseif part ~= "." then parts[#parts + 1] = part end
    end
    return "/" .. table.concat(parts, "/")
end

local function realpath(path)
    if Guard.opts and Guard.opts.realpath then return Guard.opts.realpath(path) end
    local ok, got = pcall(function()
        local p = ffi.C.gz_rg_realpath(path, nil)
        if p == nil then return nil end
        local s = ffi.string(p)
        ffi.C.gz_rg_free(p)
        return s
    end)
    return ok and got or nil
end

--- The path with symlinks followed: of the file when it's there, else of the deepest
--- folder that is, with the rest put back.
function Guard.resolve(path)
    local plain = Guard.plain(path)
    local head, rest = plain, ""
    for _i = 1, 64 do
        local real = realpath(head)
        if real then return real == "/" and (rest == "" and "/" or rest) or (real .. rest) end
        local parent, name = head:match("^(.*)/([^/]+)$")
        if not parent then break end
        head, rest = parent == "" and "/" or parent, "/" .. name .. rest
        if head == "/" then return rest end
    end
    return plain
end

local function now()
    if Guard.opts and Guard.opts.now then return Guard.opts.now() end
    return os.time()
end

--- /proc/mounts read (kept MOUNTS_FOR seconds): { { point, options } … }, or nil.
function Guard.mounts(fresh)
    if Guard._mounts and not fresh and now() - (Guard._mounts_at or 0) < Guard.MOUNTS_FOR then return Guard._mounts end
    local text
    if Guard.opts and Guard.opts.mounts then
        text = Guard.opts.mounts()
    else
        local f = (orig.io_open or io.open)("/proc/mounts", "r")
        if f then text = f:read("*a"); f:close() end
    end
    local list
    if text and text ~= "" then
        list = {}
        for line in text:gmatch("[^\n]+") do
            local point, options = line:match("^%S+%s+(%S+)%s+%S+%s+(%S+)")
            if point then
                point = point:gsub("\\040", " ")
                list[#list + 1] = { point = point, options = options }
            end
        end
    end
    Guard._mounts, Guard._mounts_at, Guard._verdicts = list, now(), {}
    return list
end

--- The mount point a (resolved) path lives on, by the mounts: the longest that holds it.
function Guard.mountOf(path, mounts)
    local best
    for _i, m in ipairs(mounts or {}) do
        local p = m.point
        if p == "/" or path == p or path:sub(1, #p + 1) == p .. "/" then
            if not best or #p >= #best then best = p end
        end
    end
    return best
end

--- How "/" is mounted: "ro", "rw", or nil when the mounts can't be read.
function Guard.rootState(fresh)
    local state
    for _i, m in ipairs(Guard.mounts(fresh) or {}) do
        if m.point == "/" then
            state = ("," .. m.options .. ","):find(",rw,", 1, true) and "rw" or "ro"
        end
    end
    return state
end

--- Is this path on the root filesystem? (symlinks followed; a folder's answer kept a while)
function Guard.onRoot(path)
    if type(path) ~= "string" or path == "" then return false end
    local real = Guard.resolve(path)
    local dir = real:match("^(.*)/[^/]*$") or "/"
    local mounts = Guard.mounts()
    local kept = Guard._verdicts and Guard._verdicts[dir]
    if kept ~= nil and real ~= dir then return kept, real end
    local on_root = false
    local device = false
    for _i, ok in ipairs(Guard.NEVER) do
        if real == ok or real:sub(1, #ok + 1) == ok .. "/" then device = true end
    end
    if device then
        on_root = false
    elseif real == "/" then
        on_root = true
    elseif mounts and Guard.kindle_mounts and Guard.rootState() == "ro" and Guard.mountOf(real, mounts) == "/" then
        -- (only while "/" is read-only: nothing that worked before could have been writing there,
        --  so an old Kindle that keeps a scratch folder on a writable root loses nothing)
        on_root = true
    else
        for _i, sys in ipairs(Guard.SYSTEM) do
            if real == sys or real:sub(1, #sys + 1) == sys .. "/" then
                -- a system folder: root's own, unless the Kindle mounts something writable of its own there
                local point = mounts and Guard.kindle_mounts and Guard.mountOf(real, mounts)
                on_root = not (point and point ~= "/" and point ~= sys)
                break
            end
        end
    end
    if Guard._verdicts then Guard._verdicts[dir] = on_root end
    return on_root, real
end

---------------------------------------------------------------- what a command would change

local ALL_ARGS = { rm = true, rmdir = true, mkdir = true, chmod = true, chown = true, chgrp = true, touch = true, tee = true,
    truncate = true, unlink = true, mv = true, mknod = true, mkfifo = true }
local LAST_ARG = { cp = true, ln = true, install = true, rsync = true }

--- Why a shell command is refused (a short reason, and the path), or nil. By its text: a
--- remount of the root filesystem, or a root path as a redirection's or a changing command's target.
function Guard.commandProblem(cmd)
    if type(cmd) ~= "string" then return nil end
    for _n, piece in ipairs(Guard.pieces(cmd)) do
        local words = piece.words
        -- (busybox rm, nice rm, VAR=x rm, a bracket: the command is the first word that isn't a wrapper)
        local at = 1
        while words[at] and (words[at]:find("^[%w_]+=") or words[at] == "busybox" or words[at] == "exec" or words[at] == "nice"
            or words[at] == "nohup" or words[at] == "(" or words[at] == "{" or words[at] == "timeout" or words[at]:find("^%d+$")) do at = at + 1 end
        local name = words[at] and words[at]:gsub("^[%(%{]+", ""):match("([^/]+)$") or ""
        if name == "mntroot" then
            if words[at + 1] ~= "ro" then return "a remount of the root filesystem", "/" end
        elseif name == "mount" then
            local rest = " " .. table.concat(words, " ", at + 1) .. " "
            local writable = rest:find("remount", 1, true) and (rest:find("[ ,=]rw[ ,]") or not rest:find("[ ,=]ro[ ,]"))
                or rest:find(" %-w ") or rest:find("%-o *rw[ ,]")
            if writable then
                local target = words[#words]
                if target == "/" or not target:find("^/") or Guard.onRoot(target) then return "a remount of the root filesystem", "/" end
            end
        elseif ALL_ARGS[name] or LAST_ARG[name] or name == "sed" or name == "dd" then
            local in_place = false
            local targets = {}
            for i = at + 1, #words do
                local w = words[i]:gsub("[%)%}]+$", "")
                if name == "sed" and (w:find("^%-i") or w == "--in-place") then in_place = true end
                if name == "dd" then
                    local of = w:match("^of=(.+)$")
                    if of then targets[#targets + 1] = of end
                elseif w:sub(1, 1) == "/" and not w:find("[%$`%*]") then
                    targets[#targets + 1] = w
                end
            end
            if LAST_ARG[name] then targets = { targets[#targets] } end
            if name ~= "sed" or in_place then
                for _i, t in ipairs(targets) do
                    if Guard.onRoot(t) then return name .. " on a system file", t end
                end
            end
        end
        -- a redirection: > path, >> path (not >&2, not 2>&1)
        for _i, target in ipairs(piece.into) do
            if target:sub(1, 1) == "/" and not target:find("[%$`]") and Guard.onRoot(target) then
                return "output written to a system file", target
            end
        end
    end
    return nil
end

--- A command line cut into its commands (at ; | & and new lines outside quotes), each as its
--- words (quotes taken off) and what its output is redirected into (pure).
function Guard.pieces(cmd)
    local pieces = {}
    local words, into, word, quote, has_word, redirect = {}, {}, {}, nil, false, false
    local function endWord()
        if has_word then
            local w = table.concat(word)
            if redirect then into[#into + 1] = w; redirect = false else words[#words + 1] = w end
        end
        word, has_word = {}, false
    end
    local function endPiece()
        endWord()
        if #words > 0 or #into > 0 then pieces[#pieces + 1] = { words = words, into = into } end
        words, into, redirect = {}, {}, false
    end
    local i, n = 1, #cmd
    while i <= n do
        local c = cmd:sub(i, i)
        if quote then
            if c == quote then quote = nil
            elseif c == "\\" and quote == '"' and i < n then i = i + 1; word[#word + 1] = cmd:sub(i, i)
            else word[#word + 1] = c end
        elseif c == "'" or c == '"' then quote, has_word = c, true
        elseif c == "\\" and i < n then i = i + 1; word[#word + 1] = cmd:sub(i, i); has_word = true
        elseif c == ">" then
            -- (a file descriptor before it, as in 2>, isn't a word)
            if has_word and table.concat(word):find("^%d+$") then word, has_word = {}, false end
            endWord()
            if cmd:sub(i + 1, i + 1) == ">" then i = i + 1 end
            if cmd:sub(i + 1, i + 1) == "&" then i = i + 1; redirect = false -- >&2: another descriptor, not a file
                while cmd:sub(i + 1, i + 1):find("%d") do i = i + 1 end
            else redirect = true end
        elseif c == ";" or c == "|" or c == "&" or c == "\n" or c == "(" or c == ")" or c == "{" or c == "}" then endPiece()
        elseif c == " " or c == "\t" then endWord()
        else word[#word + 1] = c; has_word = true end
        i = i + 1
    end
    endPiece()
    return pieces
end

---------------------------------------------------------------- refusing

local function report(what, target)
    Guard.denied = Guard.denied + 1
    -- (the log is a file too: a refusal met while saying one is only counted; the same one is said once a minute)
    if Guard._reporting then return end
    local key = tostring(what) .. "\0" .. tostring(target)
    Guard._said = Guard._said or {}
    if Guard._said[key] and now() - Guard._said[key] < 60 then return end
    Guard._said[key] = now()
    Guard._reporting = true
    local entry = { at = now(), what = what, path = target }
    table.insert(Guard.recent, entry)
    if #Guard.recent > 20 then table.remove(Guard.recent, 1) end
    local state = Guard.rootState(true)
    local line = "root filesystem guard: refused " .. tostring(what) .. " (" .. tostring(target) .. ")"
        .. (state == "rw" and "; the root filesystem is mounted read-write (not by GZreader)" or "")
    pcall(function() require("logger").warn("GZreader: " .. line) end)
    pcall(function()
        local Log = package.loaded["gzreader_log"]
        if Log and Log.warn then Log.warn(line) end
    end)
    if Guard.opts and Guard.opts.on_deny then pcall(Guard.opts.on_deny, entry) end
    Guard._reporting = false
end

local function refusePath(what, path)
    if not Guard.active then return false end
    local ok, on_root, real = pcall(Guard.onRoot, path)
    if ok and on_root then
        report(what, real or path)
        return true
    end
    return false
end

local function failure(path)
    return nil, tostring(path) .. ": " .. Guard.MESSAGE, Guard.EROFS
end

local function wrapLfs()
    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    if not ok or type(lfs) ~= "table" or Guard._lfs == lfs then return end
    Guard._lfs = lfs
    for _i, name in ipairs({ "mkdir", "rmdir", "touch" }) do
        local fn = lfs[name]
        if type(fn) == "function" then
            orig["lfs_" .. name] = fn
            lfs[name] = function(path, ...)
                if refusePath("lfs." .. name, path) then return failure(path) end
                return fn(path, ...)
            end
        end
    end
    local link = lfs.link
    if type(link) == "function" then
        orig.lfs_link = link
        lfs.link = function(old, new, ...)
            if refusePath("lfs.link", new) then return failure(new) end
            return link(old, new, ...)
        end
    end
end

--- Is this a Kindle, by what's mounted and Amazon's version file?
function Guard.isKindle()
    local has_drive = false
    for _i, m in ipairs(Guard.mounts(true) or {}) do
        if m.point == "/mnt/us" or m.point == "/mnt/base-us" then has_drive = true end
    end
    if not has_drive then return false end
    local f = (orig.io_open or io.open)("/etc/prettyversion.txt", "r") or (orig.io_open or io.open)("/etc/version.txt", "r")
    if f then f:close() end
    return f ~= nil
end

--- Put the guard in (once; again only looks for lfs, which loads later). opts (tests, the emulator):
--- force, mounts(), cwd(), realpath(path), now(), on_deny(entry), kindle_mounts (the mounts are a Kindle's).
function Guard.install(opts)
    if Guard.installed then
        if Guard.active then pcall(wrapLfs) end
        return Guard.active
    end
    Guard.opts = opts
    Guard.installed = true
    orig.io_open, orig.io_popen = io.open, io.popen
    orig.os_remove, orig.os_rename, orig.os_execute = os.remove, os.rename, os.execute
    local kindle = Guard.isKindle()
    Guard.kindle_mounts = kindle or (opts and opts.kindle_mounts) or false
    Guard.active = kindle or (opts and opts.force) or false
    if not Guard.active then return false end

    io.open = function(path, mode, ...)
        if type(mode) == "string" and mode:find("[wa+]") and refusePath("a file opened for writing", path) then return failure(path) end
        return orig.io_open(path, mode, ...)
    end
    os.remove = function(path, ...)
        if refusePath("a file removed", path) then return failure(path) end
        return orig.os_remove(path, ...)
    end
    os.rename = function(from, to, ...)
        if refusePath("a file moved", from) then return failure(from) end
        if refusePath("a file moved", to) then return failure(to) end
        return orig.os_rename(from, to, ...)
    end
    os.execute = function(cmd, ...)
        if cmd ~= nil and Guard.active then
            local ok, why, target = pcall(Guard.commandProblem, cmd)
            if ok and why then
                report(why, target)
                return orig.os_execute("exit 1") -- (what a failed command returns here)
            end
        end
        return orig.os_execute(cmd, ...)
    end
    io.popen = function(cmd, ...)
        if Guard.active then
            local ok, why, target = pcall(Guard.commandProblem, cmd)
            if ok and why then
                report(why, target)
                return nil, Guard.MESSAGE, Guard.EROFS
            end
        end
        return orig.io_popen(cmd, ...)
    end
    pcall(wrapLfs)
    local state = Guard.rootState()
    pcall(function()
        local logger = require("logger")
        if state == "rw" then
            logger.warn("GZreader: root filesystem guard on; the root filesystem is mounted read-write (not by GZreader)")
        else
            logger.info("GZreader: root filesystem guard on (root is " .. tostring(state or "unknown") .. ")")
        end
    end)
    return true
end

--- Take it out again (tests).
function Guard.uninstall()
    if not Guard.installed then return end
    if Guard.active then
        io.open, io.popen = orig.io_open, orig.io_popen
        os.remove, os.rename, os.execute = orig.os_remove, orig.os_rename, orig.os_execute
        local lfs = Guard._lfs
        if lfs then
            for _i, name in ipairs({ "mkdir", "rmdir", "touch", "link" }) do
                if orig["lfs_" .. name] then lfs[name] = orig["lfs_" .. name] end
            end
        end
    end
    Guard.installed, Guard.active, Guard.opts, Guard._lfs = false, false, nil, nil
    Guard._mounts, Guard._verdicts, Guard.denied, Guard.recent, Guard._said, Guard._reporting = nil, nil, 0, {}, nil, false
end

return Guard
