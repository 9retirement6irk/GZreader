-- GZreader's root filesystem guard (frontend/gzrootguard.lua): on a Kindle, Lua code can't
-- change the root filesystem (dm-verity on newer Kindles; the owner, 2026-12-12).
--   luajit root_guard_test.lua <repo> <a scratch folder>
local REPO, WORK = arg[1], arg[2]
local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end
local logged = {}
package.loaded["logger"] = { warn = function(...) logged[#logged + 1] = table.concat({ ... }, " ") end, info = function() end }
local lfs_calls = {}
package.loaded["libs/libkoreader-lfs"] = {
    mkdir = function(p) lfs_calls[#lfs_calls + 1] = "mkdir " .. p; return true end,
    rmdir = function(p) lfs_calls[#lfs_calls + 1] = "rmdir " .. p; return true end,
    touch = function(p) lfs_calls[#lfs_calls + 1] = "touch " .. p; return true end,
    link = function(a, b) lfs_calls[#lfs_calls + 1] = "link " .. a .. " " .. b; return true end,
}
local Guard = dofile(REPO .. "/frontend/gzrootguard.lua")
local real_open, real_execute, real_popen, real_remove, real_rename = io.open, os.execute, io.popen, os.remove, os.rename

-- a Scribe's mounts, with this test's scratch folder standing in for the drive
local root_opts = "ro,relatime"
local function mounts()
    return table.concat({
        "rootfs / rootfs rw 0 0", -- (older kernels list this first; the real one is the last "/")
        "/dev/root / ext4 " .. root_opts .. " 0 0",
        "devtmpfs /dev devtmpfs rw 0 0", "proc /proc proc rw 0 0", "sysfs /sys sysfs rw 0 0",
        "tmpfs /var tmpfs rw 0 0", "/dev/mmcblk0p9 /var/local ext4 rw 0 0", "tmpfs /tmp tmpfs rw 0 0",
        "/dev/loop0 /mnt/base-us vfat rw 0 0", "fsp /mnt/us fuse.fsp rw 0 0",
        "scratch " .. WORK .. " ext4 rw 0 0", "",
    }, "\n")
end
local denials = {}
local clock = 1000

print("== not a Kindle: nothing is put in")
check(Guard.install({ mounts = function() return "/dev/root / ext4 rw 0 0\n" end }) == false and io.open == real_open and os.execute == real_execute,
    "a device without a Kindle's drive mounted: io and os left as they are")
Guard.uninstall()

print("== a Kindle: where a path is")
check(Guard.install({ force = true, kindle_mounts = true, mounts = mounts, now = function() return clock end,
    on_deny = function(e) denials[#denials + 1] = e end }) == true, "installed")
check(Guard.install() == true, "…once (a second call changes nothing)")
check(Guard.rootState() == "ro", "\"/\" is read-only, by the mounts")
for _i, p in ipairs({ "/etc/udev/rules.d/99-bt-keyboard.rules", "/usr/local/bin/dev_is_keyboard.sh", "/usr/bin/dmcc.sh", "/opt/amazon/x",
    "/PRE_GM_DEBUGGING", "/lib/firmware/x", "/app/bin/x", "/home/root/x", "/", "/etc" }) do
    check(Guard.onRoot(p) == true, "on the root filesystem: " .. p)
end
for _i, p in ipairs({ "/mnt/us/GZreader/app/gzreader.log", "/mnt/us/documents/a.txt", "/var/local/gzreader/settings.reader.lua", "/tmp/x",
    "/var/tmp/x", "/dev/null", "/sys/class/backlight/fp9966-bl0/brightness", "/proc/sys/vm/drop_caches", WORK .. "/a/b.txt" }) do
    check(Guard.onRoot(p) == false, "not on it: " .. p)
end
check(Guard.plain("/mnt/us/../../etc/./passwd") == "/etc/passwd" and Guard.onRoot("/mnt/us/../../etc/passwd") == true, "a path that climbs out with .. is seen for what it is")
os.execute("mkdir -p '" .. WORK .. "/drive' && ln -sfn /etc '" .. WORK .. "/drive/link'")
check(Guard.onRoot(WORK .. "/drive/link/hosts") == true, "a link on the drive that points into /etc: followed")
check(Guard.mountOf("/var/local/x", Guard.mounts()) == "/var/local" and Guard.mountOf("/varnish", Guard.mounts()) == "/", "the mount a path lives on: the longest that holds it")

print("== files")
local f, err, code = io.open("/etc/gz-test-file", "w")
check(f == nil and tostring(err):find("system files", 1, true) and code == 30, "io.open for writing a system file: nil, a reason, EROFS")
check(real_open("/etc/gz-test-file", "r") == nil, "…and no file was made")
f = io.open("/etc/gz-test-file", "a"); check(f == nil, "appending: refused")
f = io.open("/etc/gz-test-file", "r+"); check(f == nil, "read and write (r+): refused")
f = io.open("/etc/hostname", "r") or io.open("/etc/passwd", "r")
check(f ~= nil, "reading a system file: as ever"); if f then f:close() end
f = io.open(WORK .. "/drive/ok.txt", "w")
check(f ~= nil, "writing on the drive: as ever"); if f then f:write("x"); f:close() end
f = io.open(WORK .. "/drive/link/gz-test-file", "w"); check(f == nil, "writing through a link into /etc: refused")
local r1, e1 = os.remove("/etc/passwd")
check(r1 == nil and tostring(e1):find("system files", 1, true) and real_open("/etc/passwd", "r") ~= nil, "os.remove of a system file: refused, the file still there")
check(os.rename(WORK .. "/drive/ok.txt", "/etc/gz-moved") == nil and real_open(WORK .. "/drive/ok.txt", "r") ~= nil, "os.rename into the system: refused")
check(os.rename("/etc/passwd", WORK .. "/drive/passwd") == nil, "os.rename out of the system (that removes it): refused")
check(os.rename(WORK .. "/drive/ok.txt", WORK .. "/drive/ok2.txt") and os.remove(WORK .. "/drive/ok2.txt"), "moving and removing on the drive: as ever")
local lfs = require("libs/libkoreader-lfs")
check(lfs.mkdir("/usr/local/bin") == nil and lfs.rmdir("/etc/udev") == nil and lfs.touch("/etc/passwd") == nil
    and lfs.link("/mnt/us/a", "/usr/bin/a") == nil and #lfs_calls == 0, "lfs mkdir, rmdir, touch, link in the system: refused")
check(lfs.mkdir("/mnt/us/GZreader/x") == true and lfs.link("/etc/passwd", "/mnt/us/p") == true and #lfs_calls == 2, "…on the drive: as ever (a link to a system file is only a read)")

print("== commands")
local bad = {
    "mntroot rw", "/usr/sbin/mntroot rw >/dev/null 2>&1", "mount -o remount,rw /", "mount -o rw,remount /", "busybox mount -o remount,rw /",
    "sync; mntroot rw && cp /mnt/us/x /etc/x", "mkdir -p /usr/local/bin", "chmod +x /usr/local/bin/dev_is_keyboard.sh",
    [[sed -i 's|^if ! \(\[ -e "/PRE_GM\)|if \1|' /usr/bin/dmcc.sh]], "rm -rf /etc/upstart/hid-passthrough.conf", "cp /mnt/us/a.conf /etc/upstart/a.conf",
    "mv /etc/hosts /mnt/us/hosts", "echo 1 > /etc/flag", "echo 1 >>/etc/flag", "ls /mnt/us | tee /etc/list", "dd if=/dev/zero of=/usr/bin/x bs=1",
    "ln -s /mnt/us/x /usr/bin/x", "touch /PRE_GM_DEBUGGING_FEATURES_ENABLED__REMOVE_AT_GMC", "( rm /etc/x ) >/dev/null 2>&1",
}
for _i, cmd in ipairs(bad) do
    check(Guard.commandProblem(cmd) ~= nil, "refused: " .. cmd)
end
local fine = {
    "mntroot ro", "ls /usr/bin /usr/sbin 2>/dev/null | awk 'tolower($0) ~ /tts/'", "cat /etc/prettyversion.txt /etc/version.txt 2>/dev/null",
    "cp /etc/prettyversion.txt /mnt/us/version.txt", "strings /usr/sbin/ttsd 2>/dev/null | head -40", "lipc-set-prop com.lab126.powerd preventScreenSaver 1",
    "echo 3 > /proc/sys/vm/drop_caches", "echo 10 > /sys/class/backlight/bl/brightness", "rm -rf /mnt/us/GZreader/app/cache/x",
    "mkdir -p /var/local/gzreader && cp /mnt/us/a /var/local/gzreader/a", "sed 's/a/b/' /etc/hosts > /tmp/hosts", "/usr/bin/gst-launch-1.0 playbin uri=file:///mnt/us/a.mp3",
    "mount -o remount,rw /mnt/us", "( ( echo x; sleep 1; echo exit ) | timeout 5 /usr/bin/ace_bt_cli; : ) >/dev/null 2>&1", "dd if=/mnt/us/a.aac bs=4096 skip=2 2>/dev/null | aplay",
    "sh /mnt/us/GZreader/app/koreader.sh", "sleep 1 && reboot &", "date -s @1700000000", "/usr/sbin/setdate 1700000000",
}
for _i, cmd in ipairs(fine) do
    check(Guard.commandProblem(cmd) == nil, "allowed: " .. cmd)
end
local marker = WORK .. "/drive/ran.txt"
real_remove(marker)
local before = Guard.denied
local status = os.execute("mntroot rw; echo ran > '" .. marker .. "'")
check(status ~= 0 and status ~= true and real_open(marker, "r") == nil, "os.execute of a remount: not run at all, a failure returned")
local p, perr = io.popen("mount -o remount,rw / 2>&1")
check(p == nil and tostring(perr):find("system files", 1, true), "io.popen of one: nil and a reason")
check(os.execute("echo ran > '" .. marker .. "'") == 0 and real_open(marker, "r") ~= nil, "an ordinary command: runs")
p = io.popen("echo hello"); local out = p and p:read("*a"); if p then p:close() end
check(out == "hello\n", "an ordinary popen: runs")
check(Guard.denied == before + 2 and #denials >= 1, "each refusal counted")
check(Guard.onRoot("/root/work/tree/koreader/gzreader.log") == true and Guard.onRoot("/home/x") == true, "on a Kindle /root and /home are on \"/\" too (by the mounts)")

print("== a refusal met while saying one")
;(function()
    -- the log is a file: if writing it is itself refused, the guard must not go round in circles
    local depth, deepest = 0, 0
    package.loaded["gzreader_log"] = { warn = function()
        depth = depth + 1; deepest = math.max(deepest, depth)
        if depth < 50 then io.open("/etc/gz-the-log", "a") end
        depth = depth - 1
    end }
    local n = Guard.denied
    check(io.open("/etc/gz-loop-test", "w") == nil and deepest == 1 and Guard.denied == n + 2, "no loop: the inner refusal is counted, not said")
    package.loaded["gzreader_log"] = nil
    local said_before = #logged
    io.open("/etc/gz-loop-test", "w"); io.open("/etc/gz-loop-test", "w")
    check(#logged == said_before and Guard.denied == n + 4, "the same refusal again within a minute: counted, not said again")
end)()

print("== what's said")
local said = table.concat(logged, "\n")
check(said:find("root filesystem guard: refused", 1, true) ~= nil and said:find("/etc/gz-test-file", 1, true) ~= nil, "a refusal is in the log, with the path")
check(not said:find("echo ran", 1, true), "…never the command's own text (it could hold anything)")
check(#Guard.recent <= 20 and Guard.recent[#Guard.recent].what ~= nil, "the last 20 kept")
root_opts = "rw,relatime"; clock = clock + 100
logged = {}
io.open("/etc/gz-test-file", "w")
check(Guard.rootState() == "rw" and table.concat(logged, "\n"):find("mounted read-write (not by GZreader)", 1, true) ~= nil,
    "someone else made \"/\" writable: said with the next refusal")
check(Guard.onRoot("/etc/x") == true and Guard.onRoot("/usr/bin/x") == true, "…and system folders are still refused")
check(Guard.onRoot("/scratch-on-root/x") == false, "…a folder that's simply on a writable root isn't (an old Kindle may keep scratch files there)")
root_opts = "ro,relatime"; clock = clock + 100
check(Guard.onRoot("/scratch-on-root/x") == true, "read-only again: everything on \"/\" refused")

print("== taken out")
Guard.uninstall()
check(io.open == real_open and io.popen == real_popen and os.execute == real_execute and os.remove == real_remove and os.rename == real_rename,
    "uninstall: io and os as they were")

print("== started with GZreader")
local reader = assert(io.open(REPO .. "/reader.lua")):read("*a")
local at_guard = reader:find('require("gzrootguard").install()', 1, true)
local at_patches = reader:find("userpatch", 1, true)
local at_device = reader:find('require("device")', 1, true)
check(at_guard ~= nil and at_patches ~= nil and at_guard < at_patches and at_guard < at_device,
    "reader.lua puts the guard in before user patches, the device and every plugin")

print(string.format("%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
