--[[--
GZreader updates from GitHub releases (replaces ZenOS's own updater, which
would install upstream ZenOS over this build).

Source: https://github.com/9retirement6irk/GZreader/releases
  * the latest release's tag is the version (v1.2.0, also "v.1.2.0");
  * if the release has an asset "gzreader-update.zip" (attached by the
    repository's release workflow), it is used: a "koreader/" folder with
    only the parts GZreader changes (frontend/, the kept plugins,
    reader.lua, koreader.sh, gzreader-version);
  * otherwise the release's own source code zip (which GitHub makes for
    every release, nothing to upload) is used: only frontend/, reader.lua,
    platform/kindle/koreader.sh and the plugins already installed are
    taken from it. The native binaries, fonts and dictionary stay as
    installed either way;
  * test builds (Settings → Updates → Test builds, off by default): the
    updater reads latest-beta.json on the repository's "updates" branch
    instead (raw.githubusercontent.com; the release's latest.json is there
    too, for the sync page), which the "GZreader test builds
    (beta)" workflow writes from every push to the "beta" branch: the same
    kind of update package, version <version>-beta.<commit>. Any test build
    other than the one installed is offered. Switched off, the next release
    is offered as usual (1.2.0 is newer than 1.2.0-beta.7);
  * no hashing on the Kindle: the download comes over HTTPS straight from
    GitHub, with GitHub's certificate checked against KOReader's list of
    authorities (gzreader_tls.lua: without that, anyone on the same Wi-Fi
    could have answered as GitHub), its size must match the size
    GitHub lists for the asset, and the zip must open and contain a
    complete GZreader layout before anything is replaced.

On a Nook (GZreader in /data/gzreader: koreader/ next to the start script
gzreader.sh) the same update is installed, and the package's copy of the
Nook's scripts then replace theirs next to koreader/: the start script
(koreader/nook-gzreader.sh → gzreader.sh) and the icon's helper
(koreader/nook-launcher.sh → launcher.sh), each by a rename: a running
script keeps reading its old copy; the new one runs from the next start
(the helper: from the Nook's next restart).

On a Kobo (GZreader in .adds/koreader) the same update is installed with
the Kobo's own start script: the package's koreader/kobo-koreader.sh (the
repository's platform/kobo/koreader.sh) becomes koreader.sh there, never
the Kindle's. A package without one (made before GZreader ran on Kobos)
leaves the Kobo's koreader.sh as it is.

Installing never touches settings/, the books, their .sdr folders, history or
the GZreader folder. Each replaced folder is renamed aside first and put back
if anything fails, then GZreader restarts.
]]

local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local ConfirmBox = require("ui/widget/confirmbox")
local UIManager = require("ui/uimanager")
local JSON = require("gzreader_json")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = ffiutil.template

local Update = {
    REPO = "9retirement6irk/GZreader",
    ASSET = "gzreader-update.zip",
    CHECK_EVERY = 24 * 3600,
    AUTO_DELAY = 20,          -- an update found: this long before installing by itself (seconds)
    AUTO_RETRY = 60,          -- not on Home or Downloads (or busy): look again this often
    AUTO_AGAIN = 6 * 3600,    -- the same version isn't tried by itself twice within this
    AUTO_BATTERY = 15,        -- not below this charge, unless charging (percent)
    state = { has_update = false },
    -- injectable for tests
    request = nil,      -- function(url, sink_or_nil) -> code, body_or_nil, headers
    root = nil,         -- koreader dir (default: current dir)
}

--- What every request says it is: GZreader/<version> (socketutil.USER_AGENT; "GZreader" where that can't be loaded).
local function userAgent()
    local ok, su = pcall(require, "socketutil")
    return ok and type(su) == "table" and su.USER_AGENT or "GZreader"
end

local function root() return Update.root or (lfs.currentdir() or ".") end

function Update.apiUrl()
    return "https://api.github.com/repos/" .. Update.REPO .. "/releases/latest"
end

Update.BETA_BRANCH = "updates"

--- Test builds instead of releases (Settings → Updates → Test builds).
function Update.betaEnabled() return G_reader_settings:isTrue("gzreader_update_beta") end

--- A file on the updates branch, as it is at commit `ref` (default: the
--- branch as it is now).
function Update.betaUrl(file, ref)
    return "https://raw.githubusercontent.com/" .. Update.REPO .. "/" .. (ref or Update.BETA_BRANCH) .. "/" .. (file or "latest-beta.json")
end

--- Where to look: the latest release, or the latest test build.
function Update.feedUrl() return Update.betaEnabled() and Update.betaUrl() or Update.apiUrl() end

--- The updates branch's commit now, or the branch's name if GitHub doesn't
--- say. raw.githubusercontent.com keeps each file of a branch for up to
--- 5 minutes, each on its own: right after a new test build, latest-beta.json
--- could still be the last build's while the zip was already the new one
--- ("the download was incomplete"). A commit's files never change, so the
--- test build's data and its zip are read at the same commit.
function Update.betaRef()
    local code, body = Update.get("https://api.github.com/repos/" .. Update.REPO .. "/commits/" .. Update.BETA_BRANCH,
        nil, "application/vnd.github.sha")
    if code == 200 and type(body) == "string" then
        local sha = body:match("^%s*(%x+)%s*$")
        if not sha then
            local ok, j = pcall(JSON.decode, body)
            sha = ok and type(j) == "table" and type(j.sha) == "string" and j.sha:match("^%x+$") or nil
        end
        if sha and #sha == 40 then return sha end
    end
    return Update.BETA_BRANCH
end

--- Fetch the feed: returns code, body, err, the url asked and (test builds)
--- the commit it was read at.
function Update.fetchFeed()
    if not Update.betaEnabled() then
        local u = Update.apiUrl()
        local code, body, err = Update.get(u)
        return code, body, err, u
    end
    local ref = Update.betaRef()
    local u = Update.betaUrl(nil, ref)
    local code, body, err = Update.get(u)
    return code, body, err, u, ref
end

function Update.pageUrl()
    return "https://github.com/" .. Update.REPO .. "/releases"
end

function Update.currentVersion()
    local f = io.open(root() .. "/gzreader-version", "rb")
    local v = f and f:read("*l")
    if f then f:close() end
    return (v and v:match("^%s*v?([%w%.%-]+)")) or "0.0.0"
end

--- -1, 0, 1 comparing dotted versions ("1.10.0" > "1.9.2"; "1.0.0-beta1" < "1.0.0").
function Update.compare(a, b)
    local function parts(v)
        local base, pre = tostring(v):gsub("^v", ""):match("^([%d%.]+)(.*)$")
        local t = {}
        for n in (base or "0"):gmatch("%d+") do t[#t + 1] = tonumber(n) end
        return t, pre or ""
    end
    local pa, prea = parts(a)
    local pb, preb = parts(b)
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then return x < y and -1 or 1 end
    end
    if prea == preb then return 0 end
    if prea == "" then return 1 end
    if preb == "" then return -1 end
    return prea < preb and -1 or 1
end

---------------------------------------------------------------- HTTP

local TRUSTED = {
    ["api.github.com"] = true, ["github.com"] = true,
    ["objects.githubusercontent.com"] = true,
    ["release-assets.githubusercontent.com"] = true,
    ["github-releases.githubusercontent.com"] = true,
    ["codeload.github.com"] = true, -- source code zips
    ["raw.githubusercontent.com"] = true, -- test builds (the updates branch)
    ["9retirement6irk.github.io"] = true, -- GZreader's site (GitHub Pages): the dictionary (gzreader_dictionary.lua)
}

local function host(u) return tostring(u):match("^https://([^/:]+)") end

--- GET following redirects (only to GitHub's hosts, only https).
--- With `path`, the body is written there. Returns code, body, err.
function Update.get(u, path, accept)
    if Update.request then return Update.request(u, path, accept) end
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socket = require("socket")
    local socketutil = require("socketutil")
    for _hop = 1, 6 do
        if not TRUSTED[host(u) or ""] then return nil, nil, "untrusted host: " .. tostring(host(u)) end
        -- (GitHub's certificate checked: gzreader_tls.lua; nothing is sent without it)
        local create, terr = require("gzreader_tls").create(host(u))
        if not create then return nil, nil, terr end
        local chunks = {}
        local sink
        if path then
            local fh = io.open(path, "wb")
            if not fh then return nil, nil, "cannot write " .. path end
            -- (its speed every 15 s in the log: gzreader_xferlog.lua)
            sink = require("gzreader_xferlog").sink(ltn12.sink.file(fh), "update")
        else
            sink = socketutil.table_sink(chunks)
        end
        socketutil:set_timeout(path and 30 or 10, path and -1 or 30)
        local ok, code, headers = pcall(function()
            return socket.skip(1, http.request{
                url = u, method = "GET", sink = sink, redirect = false, create = create,
                -- downloads accept anything: GitHub's API answers 415 to
                -- "application/octet-stream" for a release's source code zip
                headers = { ["User-Agent"] = userAgent(), ["Accept"] = accept or (path and "*/*" or "application/vnd.github+json") },
            })
        end)
        socketutil:reset_timeout()
        if not ok then return nil, nil, tostring(code) end
        if type(code) ~= "number" then return nil, nil, tostring(code) end
        if code >= 300 and code < 400 and headers and headers.location then
            u = headers.location
            if path then os.remove(path) end
        else
            return code, not path and table.concat(chunks) or nil
        end
    end
    return nil, nil, "too many redirects"
end

---------------------------------------------------------------- check

--- Parse a GitHub "latest release" JSON body into { version, url, size, notes, page }.
function Update.parseRelease(body)
    local ok, rel = pcall(JSON.decode, body or "")
    if not ok or type(rel) ~= "table" or type(rel.tag_name) ~= "string" then return nil, "bad release data" end
    local version = rel.tag_name:gsub("^[vV]%.?", "")
    local info = { version = version, tag = rel.tag_name, notes = type(rel.body) == "string" and rel.body or "",
        page = rel.html_url }
    for _i, a in ipairs(type(rel.assets) == "table" and rel.assets or {}) do
        if a.name == Update.ASSET and type(a.browser_download_url) == "string" then
            info.url = a.browser_download_url
            info.size = tonumber(a.size)
        end
    end
    if not info.url and type(rel.zipball_url) == "string" then
        -- no update package attached: GitHub's source code zip of the release
        info.url = rel.zipball_url
        info.source = true
    end
    if not info.url then return nil, "release " .. rel.tag_name .. " has nothing to download" end
    return info
end

--- Parse the updates branch's latest-beta.json into the same info.
function Update.parseBeta(body, ref)
    local ok, b = pcall(JSON.decode, body or "")
    if not ok or type(b) ~= "table" or type(b.version) ~= "string" or type(b.file) ~= "string"
            or not b.file:match("^[%w%._%-]+$") then
        return nil, "bad test build data"
    end
    local commit = type(b.commit) == "string" and b.commit:match("^%x+$") or nil
    return { version = b.version, url = Update.betaUrl(b.file, ref), size = tonumber(b.size), beta = true,
        notes = type(b.notes) == "string" and b.notes or "",
        page = commit and ("https://github.com/" .. Update.REPO .. "/commit/" .. commit) or nil }
end

--- The feed's body (a release's JSON, or the test build's latest-beta.json).
function Update.parseFeed(body, ref)
    if Update.betaEnabled() then return Update.parseBeta(body, ref) end
    return Update.parseRelease(body)
end

--- Whether `info` should be offered: a newer release; any other test build.
function Update.isNewer(info)
    if not info or not info.version then return false end
    if info.beta then return info.version ~= Update.currentVersion() end
    return Update.compare(info.version, Update.currentVersion()) > 0
end

--- Blocking check (a few seconds). Returns info or nil, err; updates state.
function Update.check()
    local code, body, err, feed, ref = Update.fetchFeed()
    Log.info("update check", feed, tostring(code or err))
    if code == 404 then
        return nil, Update.betaEnabled() and _("No test build has been published yet.") or _("No GZreader release has been published yet.")
    end
    if code ~= 200 then return nil, err or ("HTTP " .. tostring(code)) end
    local info, perr = Update.parseFeed(body, ref)
    if not info then return nil, perr end
    Update.state = { has_update = Update.isNewer(info), latest = info.version, info = info }
    G_reader_settings:saveSetting("gzreader_update_last_check", os.time())
    G_reader_settings:saveSetting("gzreader_update_latest", info.version)
    return info
end

function Update.autoCheckEnabled() return G_reader_settings:nilOrTrue("gzreader_update_auto") end

--- The version a check already found to be worth installing, or nil.
--- Nothing is fetched: this session's last check, or else the one saved
--- by an earlier check (the daily one, possibly before a restart).
function Update.known()
    local st = Update.state
    if type(st) == "table" and st.latest then return st.has_update and st.latest or nil end
    local latest = G_reader_settings:readSetting("gzreader_update_latest")
    if latest and Update.isNewer({ version = latest, beta = Update.betaEnabled() }) then return latest end
    return nil
end

--- Once a day, when online, check quietly in a subprocess. on_found(info).
function Update.backgroundCheck(on_found)
    if not Update.autoCheckEnabled() then return end
    local last = G_reader_settings:readSetting("gzreader_update_last_check") or 0
    if os.time() - last < Update.CHECK_EVERY and os.time() >= last then
        local latest = G_reader_settings:readSetting("gzreader_update_latest")
        if latest and Update.isNewer({ version = latest, beta = Update.betaEnabled() }) then
            if not (type(Update.state) == "table" and Update.state.has_update and Update.state.latest == latest) then
                Update.state = { has_update = true, latest = latest }
            end
            Update.autoInstallSoon() -- (found by an earlier check: where to get it is asked again when it's time)
        end
        return
    end
    Update.fetchInBackground(function(info)
        Update.autoInstallSoon()
        if on_found then on_found(info) end
    end)
end

--- Ask the feed in a subprocess; Update.state and the saved check follow.
--- on_found(info) when what it found is worth installing.
function Update.fetchInBackground(on_found)
    if Update.fetching then return end
    local NetworkMgr = require("ui/network/manager")
    if not NetworkMgr:isConnected() then return end
    local pid, fd = ffiutil.runInSubProcess(function(_p, wfd)
        require("gzreader_async").lowerPriority(require("gzreader_async").NICE) -- (page turns first)
        local code, body, _, _, ref = Update.fetchFeed()
        -- (the commit it was read at on the first line)
        ffiutil.writeToFD(wfd, code == 200 and ((ref or "") .. "\n" .. body) or "", true)
    end, true)
    if not pid then return end
    Update.fetching = true
    local tries = 0
    local out = require("gzreader_async").reader(fd) -- (GitHub's release JSON can be over a pipe's 64 KB)
    local function poll()
        tries = tries + 1
        out:drain()
        if ffiutil.isSubProcessDone(pid) then
            Update.fetching = nil
            local ref, body = (out:finish() or ""):match("^([^\n]*)\n(.*)$")
            local info = body and body ~= "" and Update.parseFeed(body, ref ~= "" and ref or nil)
            G_reader_settings:saveSetting("gzreader_update_last_check", os.time())
            if info then
                G_reader_settings:saveSetting("gzreader_update_latest", info.version)
                Update.state = { has_update = Update.isNewer(info), latest = info.version, info = info }
                Log.info("update background check: latest", info.version, "installed", Update.currentVersion())
                if Update.state.has_update and on_found then on_found(info) end
            end
            return
        end
        if tries > 60 then Update.fetching = nil; ffiutil.terminateSubProcess(pid); return end
        UIManager:scheduleIn(1, poll)
    end
    UIManager:scheduleIn(1, poll)
end

---------------------------------------------------------------- installing by itself
-- "Install updates automatically" (off unless turned on, here or from the
-- device hub): an update a check found is downloaded and installed, and
-- GZreader restarts, without asking, but only while Home or the Downloads tab
-- is on screen with nothing over it. Never in a book or another tab, while
-- something downloads or plays, or on a nearly empty battery. Until then it
-- looks again every AUTO_RETRY seconds.

function Update.autoInstallEnabled() return G_reader_settings:isTrue("gzreader_update_install") end

function Update.setAutoInstall(on)
    G_reader_settings:saveSetting("gzreader_update_install", on and true or false)
    Log.info("update: install automatically", on and "on" or "off")
    if on then Update.autoInstallSoon() end
end

--- Where GZreader is, if an update may install itself there: "home",
--- "downloads", or nil (a book, another tab, a window or menu open).
function Update.idlePlace()
    local ok, place = pcall(function()
        if require("apps/reader/readerui").instance then return nil end
        local fm = require("apps/filemanager/filemanager").instance
        if not fm then return nil end
        local zen = fm.zenos or rawget(_G, "__ZEN_UI_PLUGIN")
        local home = zen and require("common/shared_state").get(zen, "home")
        if home and type(home.isActiveOnTop) == "function" and home.isActiveOnTop() then return "home" end
        local gz = fm.gzreader
        if gz and type(gz.downloadsTabShowing) == "function" and gz:downloadsTabShowing() then
            local stack = UIManager._window_stack or {}
            local top = stack[#stack] and stack[#stack].widget
            if top == fm then return "downloads" end
        end
        return nil
    end)
    return ok and place or nil
end

--- Why an automatic install has to wait, or nil: "downloading", "awake"
--- (something plays or works and keeps the device awake), "battery".
function Update.autoBusy()
    local okd, Download = pcall(require, "gzreader_download")
    if okd and type(Download) == "table" and (Download.active or (type(Download.queue) == "table" and #Download.queue > 0)) then return "downloading" end
    local oka, Awake = pcall(require, "gzreader_awake")
    if oka and type(Awake) == "table" and type(Awake.holders) == "table" and next(Awake.holders) ~= nil then return "awake" end
    local okp, low = pcall(function()
        local powerd = require("device"):getPowerDevice()
        local level = powerd:getCapacity()
        if powerd.batt_capacity_unavailable or type(level) ~= "number" or not (level >= 0 and level <= 100) then return true end
        return level < Update.AUTO_BATTERY and not powerd:isCharging()
    end)
    if not okp or low then return "battery" end
    return nil
end

--- Install the update a check found, if it may be done now. Returns
--- "started", "wait" (not now: look again), or nil (nothing to do).
function Update.autoInstall()
    -- (`Update.install_once`: asked for once from the device hub, gzreader_hubactions.lua, whatever the setting)
    if not (Update.autoInstallEnabled() or Update.install_once) or Update.installing then return nil end
    local st = Update.state
    if not (type(st) == "table" and st.has_update and st.latest) then return nil end
    local tried = G_reader_settings:readSetting("gzreader_update_install_tried")
    if not Update.install_once and type(tried) == "table" and tried.version == st.latest and os.time() >= (tried.at or 0)
        and os.time() - (tried.at or 0) < Update.AUTO_AGAIN then return nil end
    local place = Update.idlePlace()
    if not place or Update.autoBusy() then return "wait" end
    if not require("ui/network/manager"):isConnected() then return "wait" end
    if not st.info then
        Update.fetchInBackground() -- (known from an earlier run: where to get it)
        return "wait"
    end
    G_reader_settings:saveSetting("gzreader_update_install_tried", { version = st.latest, at = os.time() })
    Log.info("update: installing", st.latest, "automatically, from", place)
    Update.installing = true
    Update.download(st.info)
    return "started"
end

--- Try in `delay` seconds (AUTO_DELAY), and keep looking while it has to wait.
function Update.autoInstallSoon(delay)
    if not (Update.autoInstallEnabled() or Update.install_once) or Update._auto_timer then return end
    Update._auto_timer = function()
        Update._auto_timer = nil
        if Update.autoInstall() == "wait" then Update.autoInstallSoon(Update.AUTO_RETRY) end
    end
    UIManager:scheduleIn(delay or Update.AUTO_DELAY, Update._auto_timer)
end

---------------------------------------------------------------- install

local function exists(p) return lfs.attributes(p, "mode") ~= nil end
local function isDir(p) return lfs.attributes(p, "mode") == "directory" end

local function rmTree(p)
    if lfs.attributes(p, "mode") == "directory" then
        for e in lfs.dir(p) do
            if e ~= "." and e ~= ".." then rmTree(p .. "/" .. e) end
        end
        lfs.rmdir(p)
    else
        os.remove(p)
    end
end

--- Copy a file or a folder (and what's in it) to `dest`. Returns true or nil.
local function copyTree(from, dest)
    local mode = lfs.attributes(from, "mode")
    if mode == "directory" then
        if not isDir(dest) and not lfs.mkdir(dest) then return nil end
        for e in lfs.dir(from) do
            if e ~= "." and e ~= ".." and not copyTree(from .. "/" .. e, dest .. "/" .. e) then return nil end
        end
        return true
    end
    local inf = io.open(from, "rb")
    if not inf then return nil end
    local out = io.open(dest, "wb")
    if not out then inf:close(); return nil end
    local ok = true
    while true do
        local chunk = inf:read(65536)
        if not chunk then break end
        if not out:write(chunk) then ok = false; break end
    end
    inf:close()
    if not out:close() then ok = false end
    return ok or nil
end
Update.copyTree = copyTree

--- Write `data` to `path`, making its folders. Returns true or nil.
function Update.writeFile(path, data)
    local dir = path:match("^(.*)/[^/]*$")
    if dir and not isDir(dir) then
        local at = ""
        for part in dir:gmatch("[^/]+") do
            at = at .. "/" .. part
            if not isDir(at) then lfs.mkdir(at) end
        end
        if dir:sub(1, 1) ~= "/" then return nil end
    end
    local f = io.open(path, "wb")
    if not f then return nil end
    local ok = f:write(data)
    return (f:close() and ok) and true or nil
end

--- Bytes free for us on the disk that holds `path` (nil: can't tell); a
--- test replaces it.
function Update.freeSpace(path)
    local ok, free = pcall(function()
        local ffi = require("ffi")
        require("ffi/posix_h")
        local st = ffi.new("struct statvfs")
        if ffi.C.statvfs(path, st) ~= 0 then return nil end
        return tonumber(st.f_bavail) * tonumber(st.f_bsize)
    end)
    return ok and free or nil
end

--- The disk a path is on; a test replaces it.
function Update.devOf(p) return lfs.attributes(p, "dev") end

--- The Nook's card (the start script says where), or nil; a test replaces it.
function Update.cardDir() return os.getenv("GZ_NOOK_HOME") end

--- Where an update is downloaded and unpacked: next to GZreader, or, when
--- that disk hasn't room for it (the Nook 1st Edition: GZreader shares a
--- 242 MB disk with Android, and it can be full), on the Nook's card.
--- `need`: bytes (the download and what it unpacks to). Returns the folder
--- and whether it's elsewhere (another disk: installed by copying).
function Update.workDir(need)
    local base = root()
    local here = base .. "/.gzreader-update"
    local free = Update.freeSpace(base)
    if not free or free >= need then return here, false end
    local card = Update.cardDir()
    if card and card ~= "" and isDir(card) then
        local cfree = Update.freeSpace(card)
        if not cfree or cfree >= need then
            lfs.mkdir(card .. "/GZreader")
            Log.info("update: not enough room next to GZreader (" .. math.floor(free / 1048576) .. " MB free), using the card")
            return card .. "/GZreader/.gzreader-update", true
        end
    end
    return here, false -- (try anyway: it says what failed)
end

--- The Nook's scripts in an update, and where they go next to koreader/.
local NOOK_SCRIPTS = { ["nook-gzreader.sh"] = "gzreader.sh", ["nook-launcher.sh"] = "launcher.sh" }
local NOOK_SCRIPT = "nook-gzreader.sh" -- (the start script: a Nook install has it)

--- The Kobo's start script in an update (installed as koreader.sh on a Kobo only).
local KOBO_SCRIPT = "kobo-koreader.sh"

--- Is this a Kobo? (a test replaces it)
function Update.isKobo()
    local ok, Device = pcall(require, "device")
    return ok and type(Device) == "table" and Device.isKobo ~= nil and Device:isKobo() == true
end

--- The Nook's start script next to koreader/ (nil: not a Nook install).
local function nookScript(base)
    local p = base .. "/../gzreader.sh"
    return lfs.attributes(p, "mode") == "file" and p or nil
end

--- Things an update may replace, relative to koreader/. Anything else in
--- the package is ignored (settings, books, history are never in it).
local function allowed(rel)
    return rel == "frontend" or rel == "reader.lua" or rel == "koreader.sh" or rel == "gzreader-version" or NOOK_SCRIPTS[rel] ~= nil
        or rel == "git-rev" or rel:match("^plugins/[%w_%-]+%.koplugin$") ~= nil
end

--- What the packages leave out (tools/gzreader/package-common.sh: GZ_DOWNLOADED,
--- GZ_NO_KEYBOARDS), left out of a source code zip too: downloads of their own
--- (gzreader_assets.lua), and the Chinese keyboards.
Update.NOT_PACKAGED = {
    ["plugins/gzreader.koplugin/data/games/words_en.txt"] = true,
    ["plugins/gzreader.koplugin/data/games/dictionary_easy_en.txt"] = true,
    ["plugins/gzreader.koplugin/data/games/dictionary_hard_en.txt"] = true,
    ["plugins/gzreader.koplugin/fonts/OpenMoji-color-glyf_colr_0.ttf"] = true,
    ["frontend/ui/data/keyboardlayouts/zh_keyboard.lua"] = true,
    ["frontend/ui/data/keyboardlayouts/zh_CN_keyboard.lua"] = true,
    ["frontend/ui/data/keyboardlayouts/zh_pinyin_data.lua"] = true,
    ["frontend/ui/data/keyboardlayouts/zh_stroke_data.lua"] = true,
}

--- For a source code zip: where (relative to koreader/) a file of the
--- repository goes, or nil to skip it. `rel` has the zip's top folder removed.
local function sourceTarget(rel, base)
    if Update.NOT_PACKAGED[rel] then return nil end
    if rel == "reader.lua" then return "reader.lua" end
    if rel == "platform/kindle/koreader.sh" then return "koreader.sh" end
    if rel == "platform/kobo/koreader.sh" then return KOBO_SCRIPT end
    if rel == "platform/nook/gzreader.sh" then return NOOK_SCRIPT end
    if rel == "platform/nook/launcher.sh" then return "nook-launcher.sh" end
    if rel:match("^frontend/") then return rel end
    local plugin, rest = rel:match("^plugins/([%w_%-]+%.koplugin)/(.+)$")
    if plugin and isDir(base .. "/plugins/" .. plugin) then -- only plugins this install has
        if plugin == "zenos.koplugin" and rest:match("^locales/.+%.po$") and not rest:match("/en%.po$") then
            return nil -- English only, like the full package
        end
        return "plugins/" .. plugin .. "/" .. rest
    end
    return nil
end

--- Unpack `zip` and swap its parts into the koreader folder.
--- opts.source: the zip is GitHub's source code zip (opts.version is then
--- written as the installed version). Returns true or nil, err (the
--- installation is unchanged on failure).
function Update.apply(zip, opts)
    opts = opts or {}
    local Archiver = require("ffi/archiver")
    local base = root()
    -- (opts.stage: on another disk, the Nook's card when GZreader's is full)
    local stage = opts.stage or (base .. "/.gzreader-update")
    local elsewhere = opts.stage ~= nil
    rmTree(stage)
    lfs.mkdir(stage)
    local reader = Archiver.Reader:new()
    if not reader:open(zip) then return nil, "cannot open update package" end
    local n = 0
    for entry in reader:iterate() do
        local p = entry.path
        if p:find("%.%.") or p:sub(1, 1) == "/" then reader:close(); rmTree(stage); return nil, "unsafe path in package: " .. p end
        if entry.mode == "file" then
            local dest = p
            if opts.source then
                local target = sourceTarget(p:match("^[^/]+/(.+)$") or "", base)
                dest = target and ("koreader/" .. target)
            end
            if dest then
                local okx
                if elsewhere then
                    -- (the card is FAT: libarchive's own writing fails there
                    -- setting owners and modes; the bytes are written here)
                    local data = reader:extractToMemory(p)
                    okx = data and Update.writeFile(stage .. "/" .. dest, data)
                else
                    okx = reader:extractToPath(p, stage .. "/" .. dest)
                end
                if not okx then
                    reader:close(); rmTree(stage); return nil, "could not unpack " .. p
                end
                n = n + 1
            end
        end
    end
    reader:close()
    local src = stage .. "/koreader"
    if opts.source and opts.version and isDir(src) then
        local vf = io.open(src .. "/gzreader-version", "wb")
        if vf then vf:write(opts.version, "\n"); vf:close() end
        -- the source zip has no git-rev: keep KOReader's version label current
        -- (About, crash.log) as "<base>-gzreader-<version>"
        local cur = io.open(root() .. "/git-rev", "rb")
        local rev_base = cur and (cur:read("*l") or ""):match("^(.-)%-gzreader%-") or nil
        if cur then cur:close() end
        if rev_base and rev_base ~= "" then
            local gf = io.open(src .. "/git-rev", "wb")
            if gf then gf:write(rev_base, "-gzreader-", opts.version, "\n"); gf:close() end
        end
    end
    if n == 0 or not isDir(src .. "/frontend") or not exists(src .. "/plugins/gzreader.koplugin/main.lua")
            or not exists(src .. "/gzreader-version") then
        rmTree(stage)
        return nil, "the package doesn't look like a GZreader update"
    end
    -- A Kobo: its own start script as koreader.sh, never the Kindle's.
    if Update.isKobo() then
        os.remove(src .. "/koreader.sh")
        if exists(src .. "/" .. KOBO_SCRIPT) then
            if not os.rename(src .. "/" .. KOBO_SCRIPT, src .. "/koreader.sh") then
                rmTree(stage)
                return nil, "could not unpack the Kobo's start script"
            end
        else
            Log.info("update: no Kobo start script in the package; koreader.sh kept as it is")
        end
    end
    -- Work out what to replace.
    local items = {}
    local nook = nookScript(base)
    for e in lfs.dir(src) do
        if e ~= "." and e ~= ".." and e ~= "plugins" and allowed(e) and (not NOOK_SCRIPTS[e] or nook) then
            items[#items + 1] = e
        end
    end
    if isDir(src .. "/plugins") then
        for e in lfs.dir(src .. "/plugins") do
            if allowed("plugins/" .. e) then items[#items + 1] = "plugins/" .. e end
        end
    end
    -- Swap each part. Next to it on the same disk: current -> .gz-old, new ->
    -- current (renamed). Elsewhere (the update unpacked on the Nook's card,
    -- or a part that lives on the card: the Nook's start script mounts it
    -- into koreader/): the current part copied aside (to put back), taken
    -- out, the new one copied in; never more than one part's difference in
    -- room needed. Any failure puts every part back.
    local keep = stage .. "/kept"
    local devOf = Update.devOf
    local function parentOf(p) return p:match("^(.*)/[^/]+$") end
    local function byCopy(cur)
        if elsewhere then return true end
        local at = exists(cur) and cur or parentOf(cur)
        local d = devOf(at)
        if d ~= devOf(src) then return true end
        return exists(cur) and d ~= devOf(parentOf(cur)) -- (a mount point)
    end
    local done = {}
    local function fail(msg)
        for i = #done, 1, -1 do
            local rel, how = done[i][1], done[i][2]
            local cur = base .. "/" .. rel
            rmTree(cur)
            if how == "copy" then
                if exists(keep .. "/" .. rel) and not Update.copyTree(keep .. "/" .. rel, cur) then
                    Log.err("update: could not put back", rel)
                end
            elseif exists(cur .. ".gz-old") then
                os.rename(cur .. ".gz-old", cur)
            end
        end
        rmTree(stage)
        return nil, msg
    end
    for _i, rel in ipairs(items) do
        local cur = base .. "/" .. rel
        if byCopy(cur) then
            if not isDir(keep) then lfs.mkdir(keep); lfs.mkdir(keep .. "/plugins") end
            if exists(cur) and not Update.copyTree(cur, keep .. "/" .. rel) then
                return fail("could not keep a copy of " .. rel .. " (is the disk full?)")
            end
            done[#done + 1] = { rel, "copy" }
            rmTree(cur)
            if not Update.copyTree(src .. "/" .. rel, cur) then
                return fail("could not install " .. rel .. " (not enough room?)")
            end
        else
            local old = cur .. ".gz-old"
            rmTree(old)
            if exists(cur) and not os.rename(cur, old) then return fail("could not move " .. rel) end
            if not os.rename(src .. "/" .. rel, cur) then
                if exists(old) then os.rename(old, cur) end
                return fail("could not install " .. rel)
            end
            done[#done + 1] = { rel, "rename" }
        end
    end
    for _i, d in ipairs(done) do
        if d[2] == "rename" then rmTree(base .. "/" .. d[1] .. ".gz-old") end
    end
    rmTree(stage)
    -- the Nook's scripts: each a whole new file renamed over the old one
    -- (sh reads a running script as it goes; it keeps the old file)
    for from, to in pairs(nook and NOOK_SCRIPTS or {}) do
        if exists(base .. "/" .. from) then
            local dest = base .. "/../" .. to
            local new = io.open(base .. "/" .. from, "rb")
            local body = new and new:read("*a")
            if new then new:close() end
            local tmp = dest .. ".gz-new"
            local out = body and body:match("^#!") and io.open(tmp, "wb")
            if out and out:write(body) and out:close() and os.rename(tmp, dest) then
                Log.info("update: the Nook's", to, "updated")
            else
                if out then os.remove(tmp) end
                Log.warn("update: the Nook's", to, "not updated (kept as it was)")
            end
        end
    end
    if nook then
        -- (the Nook's start script records GZreader's code on the card again
        -- before it runs: platform/nook/gzreader.sh, manifest_check)
        local m = io.open(base .. "/../app-manifest.renew", "w")
        if m then m:write(Update.currentVersion(), "\n"); m:close() end
    end
    Log.info("update installed", Update.currentVersion(), "items", #done)
    return true
end

--[[ Updating's bar (touch screens). The owner, 2026-12-21: "make connecting to WiFi and updating GZreader show as a
bar at the top like printing and downloading does". Checking, downloading, installing and restarting say so on the strip
across the top of the screen that printing and downloads have (gzreader_printbanner.lua), in place of messages and a
window that had to be waited out:

  Checking for GZreader updates…
  Updating to GZreader 2026.12.21 · 34% of 9.1 MB                      [ Stop ]
  GZreader 2026.12.21 is ready · it installs at Home                   [ Install ]
  Installing GZreader 2026.12.21…
  GZreader 2026.12.21 installed. Restarting…

The Kindle can be used while it downloads, as while a book downloads; Stop stops it. Installing restarts GZreader, so
it's done once nothing's open (Home or the Downloads tab on screen, as an automatic install waits for), never under an
open book or note: till then the bar says it's ready (a tap beside its key puts it away), and its Install installs at
once (an open book is closed the usual way first). Kindles without a touch screen keep the window. ]]

--- Is the bar used here? A touch screen (its keys are tapped), as the download bar.
function Update.barOn()
    local ok, touch = pcall(function() return require("gzreader_touch").on() end)
    return ok and touch == true
end

--- Put the bar away.
function Update.closeBar()
    local b = Update.bar
    Update.bar = nil
    if b and not b.closed then UIManager:close(b) end
end

--- A new bar saying `text`; `opts`: the banner's (button, on_cancel, cancel_text, on_tap, no_key, frac).
function Update.newBar(text, opts)
    Update.closeBar()
    opts = opts or {}
    opts.name, opts.text = "update banner", text
    local b = require("gzreader_printbanner"):new(opts)
    Update.bar = b
    UIManager:show(b)
    return b
end

--- The bar says `text` at once: what comes next keeps the screen from being drawn for a while (checking, installing).
function Update.barNow(text)
    local b = Update.newBar(text, { no_key = true })
    UIManager:forceRePaint()
    return b
end

--- `text` said on the bar: for `after` seconds when `ok`, else until it's tapped. A message instead when it's too long
--- for the bar (the reason in it would be cut off).
function Update.barSay(text, ok, after)
    text = tostring(text):gsub("\n", " ")
    local B = require("gzreader_printbanner")
    if type(B.fits) == "function" and not B.fits(text) then
        Update.closeBar()
        UIManager:show(InfoMessage:new{ text = text, timeout = ok and after or nil })
        return
    end
    local b = Update.newBar(text, {})
    b:finish(text, ok, ok and after or nil)
    return b
end

--- What the bar says while an update downloads, `got` bytes of `info.size` (when known), and how far (0 to 1, or nil).
function Update.barWords(info, got)
    local text = T(_("Updating to GZreader %1"), info.version)
    local total, size = tonumber(info.size) or 0, require("gzreader_progress").size
    got = tonumber(got) or 0
    if total > 0 then
        local frac = math.min(1, got / total)
        return text .. " \u{00B7} " .. T(_("%1% of %2"), math.floor(frac * 100), size(total)), frac
    end
    if got > 0 then text = text .. " \u{00B7} " .. T(_("%1 so far"), size(got)) end
    return text, nil
end

--- The windows across the top of the screen (a print's, a download's, Wi-Fi's, a report's, this): over any screen,
--- so left out when looking at what's on it.
Update.STRIPS = { ["print banner"] = true, ["download banner"] = true, ["wifi banner"] = true, ["update banner"] = true,
    ["report banner"] = true }

--- Update.idlePlace() with the strips across the top left out of the screen's windows while it looks.
function Update.idleUnderStrips()
    local stack = UIManager._window_stack
    if type(stack) ~= "table" then return Update.idlePlace() end
    local held = {}
    for i = #stack, 1, -1 do
        local w = stack[i] and stack[i].widget
        -- (or any other strip, whatever it's called: gzreader_noticebar.lua's)
        if type(w) == "table" and (Update.STRIPS[w.name] or w.gz_strip == true) then held[#held + 1] = { at = i, win = table.remove(stack, i) } end
    end
    local ok, place = pcall(Update.idlePlace)
    for j = #held, 1, -1 do table.insert(stack, held[j].at, held[j].win) end
    return ok and place or nil
end

Update.READY_LOOK = 5 -- (s) downloaded with something open: how often it looks for Home again (not while asleep)

--- Downloaded, the bar up: `install()` now when nothing's open, else once Home or Downloads is on screen again (looked
--- for every READY_LOOK s) or the bar's Install is tapped. A tap beside the key puts the bar away (it still installs at
--- Home); Update.run brings it back.
function Update.installWhenQuiet(info, install)
    if Update.idleUnderStrips() then return install() end
    Log.info("update: downloaded", info.version, "; it installs once nothing's open")
    local function look()
        if Update._ready ~= look then return end
        if Update.idleUnderStrips() then
            Update._ready = nil
            return install()
        end
        UIManager:scheduleIn(Update.READY_LOOK, look)
    end
    Update._ready = look
    Update.readyBar = function()
        Update.newBar(T(_("GZreader %1 is ready \u{00B7} it installs at Home"), info.version), {
            button = _("Install"), cancel_text = _("Installing…"),
            on_cancel = function()
                Update._ready = nil
                Log.info("update: Install tapped")
                UIManager:nextTick(install)
            end,
            on_tap = Update.closeBar,
        })
    end
    Update.readyBar()
    UIManager:scheduleIn(Update.READY_LOOK, look)
end

--[[ An update's there (touch screens). The owner, 2026-12-21: "make the update pop up show as a bar too with a button
for changelog and a button to update and a button to cancel". In place of the window in the middle of the screen with
the start of the notes, the bar asks:

  GZreader 2026.12.21 is available               [ Changelog ] [ Update ] [ Cancel ]

Changelog opens what came with that version (a release's notes, whole; a test build's newest changes) and the version
installed now, in a window under the bar: the bar's keys stay in reach while it's read. Update downloads it (the bar
then says how far, as before). Cancel puts the bar away. The bar stays until one of them is tapped, and the Kindle can
be used under it meanwhile; a download's bar comes over it (gzreader_downloadbanner.lua). Kindles without a touch
screen keep the window. ]]

--- What the bar asks: the longest of these that fits beside its keys (`fits(text)`): the version whole; a test build by
--- its last part (the build); that there's one.
function Update.askWords(info, fits)
    local version = tostring(info.version or "")
    local full = T(info.beta and _("Test build %1 is available") or _("GZreader %1 is available"), version)
    if fits(full) then return full end
    local build = info.beta and version:match("%-beta%.(%w+)$")
    if build then
        local short = T(_("Test build %1 is available"), build)
        if fits(short) then return short end
    end
    return _("An update is available")
end

--- What Changelog shows for the update `info`: the version installed now, what came with the new one (its notes, whole),
--- that nothing of yours is lost, and where a release's page is.
function Update.notesText(info)
    local parts = { T(_("Installed now: %1"), Update.currentVersion()) }
    local notes = type(info.notes) == "string" and info.notes:match("^%s*(.-)%s*$") or ""
    if notes ~= "" then parts[#parts + 1] = notes end
    parts[#parts + 1] = _("Your settings, books and reading progress are kept.")
    if not info.beta and type(info.page) == "string" and info.page ~= "" then
        parts[#parts + 1] = T(_("Full release notes: %1"), info.page)
    end
    return table.concat(parts, "\n\n")
end

--- Put Changelog's window away, if it's open.
function Update.closeNotes()
    local win = Update.notes_win
    Update.notes_win = nil
    if win then UIManager:close(win) end
end

--- Changelog on the asking bar: Update.notesText in a window that starts under the bar (as far from the screen's foot),
--- so its top row isn't under the bar. One at a time.
function Update.showNotes(info)
    if Update.notes_win then return Update.notes_win end
    local Screen = require("device").screen
    local bar_h = Screen:scaleBySize(tonumber(require("gzreader_printbanner").HEIGHT) or 38)
    local win = require("ui/widget/textviewer"):new{
        title = T(info.beta and _("Test build %1") or _("GZreader %1"), tostring(info.version or "")),
        text = Update.notesText(info),
        height = Screen:getHeight() - 2 * (bar_h + Screen:scaleBySize(6)),
    }
    -- (closed by its own key, a tap beside it, or with everything else: not "open" any more)
    local was_closed = win.onCloseWidget
    win.onCloseWidget = function(self, ...)
        if Update.notes_win == self then Update.notes_win = nil end
        if was_closed then return was_closed(self, ...) end
    end
    Update.notes_win = win
    UIManager:show(win)
    return win
end

--- The update `info` is there: asked on the bar, with Changelog, Update and Cancel.
function Update.ask(info)
    Update.closeNotes()
    local keys = {
        { text = _("Changelog"), callback = function() Update.showNotes(info) end },
        { text = _("Update"), strong = true, callback = function()
            Update.closeNotes()
            Update.closeBar()
            if Update.installing then return end -- (started meanwhile: automatically, from the hub)
            Log.info("update: Update tapped on the bar,", tostring(info.version))
            -- Wi-Fi may have gone idle while the bar was up
            require("gzreader_net").run(function() Update.download(info) end, { reason = "update" })
        end },
        { text = _("Cancel"), callback = function()
            Update.closeNotes()
            Update.closeBar()
        end },
    }
    local B = require("gzreader_printbanner")
    local function fits(text) return type(B.fitsBeside) ~= "function" or B.fitsBeside(text, keys) == true end
    -- (`gz_asks`: nothing's going on under it, so a download's bar doesn't wait for it)
    local bar = Update.newBar(Update.askWords(info, fits), { keys = keys, gz_asks = true })
    Log.info("update: asked on the bar,", tostring(info.version))
    return bar
end

--- Full flow from the menu: check, confirm, download (background), install, restart.
function Update.run()
    -- (one at a time: one's downloading, its bar up; one that's ready brings its bar back)
    if Update.installing then
        if Update._ready and Update.readyBar and not (Update.bar and not Update.bar.closed) then Update.readyBar() end
        return
    end
    require("gzreader_net").run(function()
        local bar = Update.barOn()
        local busy
        if bar then
            Update.closeNotes() -- (an earlier question's Changelog: asked anew)
            Update.barNow(_("Checking for GZreader updates…"))
        else
            busy = InfoMessage:new{ text = _("Checking for GZreader updates…"), timeout = 0 }
            UIManager:show(busy)
            UIManager:forceRePaint()
        end
        local info, err = Update.check()
        if busy then UIManager:close(busy) end
        if not info then
            local text = T(_("Couldn't check for updates:\n%1"), tostring(err))
            if bar then return Update.barSay(text, false) end
            UIManager:show(InfoMessage:new{ text = text })
            return
        end
        if not Update.isNewer(info) then
            local text = T(_("GZreader %1 is up to date."), Update.currentVersion())
            if bar then return Update.barSay(text, true, 4) end
            UIManager:show(InfoMessage:new{ text = text, timeout = 4 })
            return
        end
        if bar then return Update.ask(info) end -- (asked on the bar: Changelog, Update, Cancel)
        local notes = info.notes ~= "" and ("\n\n" .. info.notes:sub(1, 600)) or ""
        UIManager:show(ConfirmBox:new{
            text = T(info.beta and _("Test build %1 is available (installed: %2).%3\n\nYour settings, books and reading progress are kept.")
                    or _("GZreader %1 is available (installed: %2).%3\n\nYour settings, books and reading progress are kept."),
                info.version, Update.currentVersion(), notes),
            ok_text = _("Update"),
            ok_callback = function()
                if Update.installing then return end -- (started meanwhile: automatically, from the hub)
                -- Wi-Fi may have gone idle while the question was open
                require("gzreader_net").run(function() Update.download(info) end, { reason = "update" })
            end,
        })
    end, { reason = "checking for updates" })
end

--- Before restarting: an open book is closed the usual way first (its page,
--- bookmarks and highlights written to its file; its place queued for
--- Grimmory). Restarting quit with the book open, so none of that was
--- written: on a Kindle Scribe a book read for minutes reopened at its
--- first page and lost the bookmarks Grimmory had given it (2026-11-16).
--- Returns true when a book was open (the restart then waits a moment).
function Update.closeBook()
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local reader = ReaderUI and ReaderUI.instance
    if not reader or not reader.document then return false end
    Log.info("update: closing the open book before restarting")
    -- to Home (as the Home button does): closing the reader alone leaves
    -- nothing on screen, and KOReader then quits for good instead of restarting
    local ok = pcall(reader.onHome, reader)
    if not ok then pcall(reader.onClose, reader) end
    return true
end

--- While the update downloads, GZreader's other network work waits: the
--- background requests (syncs, shelves, Immich pictures, covers…) and the
--- book downloads, paused and carried on afterwards. Waking from a long
--- sleep they all start in the same minute, and a Scribe's update download
--- crawled beside them (2026-11-23). At most this long.
Update.HOLD_MAX = 600

local HOLD = "an update downloads"
function Update.holdOthers()
    pcall(function() require("gzreader_async").pause(HOLD, Update.HOLD_MAX) end)
    pcall(function() require("gzreader_download").hold(HOLD) end)
end

function Update.releaseOthers()
    pcall(function() require("gzreader_download").release() end)
    pcall(function() require("gzreader_async").resume("the update is downloaded", HOLD) end)
end

function Update.download(info)
    local ProgressbarDialog = require("gzreader_progress")
    local Net = require("gzreader_net")
    local bar = Update.barOn() -- (touch screens: the bar across the top, the Kindle usable meanwhile)
    local function say(text, ok, after)
        if bar then return Update.barSay(text, ok, after) end
        return UIManager:show(InfoMessage:new{ text = text, timeout = ok and after or nil })
    end
    -- (the download, and what it unpacks to: about three times its size)
    -- (and a copy of the parts it replaces when they're on another disk)
    local work, elsewhere = Update.workDir((info.size or (12 * 1024 * 1024)) * 5)
    local zip = elsewhere and (work .. ".zip") or (DataStorage:getDataDir() .. "/cache/gzreader-update.zip")
    lfs.mkdir(DataStorage:getDataDir() .. "/cache")
    os.remove(zip)
    local pid, fd = ffiutil.runInSubProcess(function(_p, wfd)
        require("gzreader_async").lowerPriority(require("gzreader_async").NICE) -- (page turns first)
        local code, _, err = Update.get(info.url, zip)
        ffiutil.writeToFD(wfd, code == 200 and "ok" or ("err " .. tostring(code or err)), true)
    end, true)
    if not pid then
        Update.installing = nil -- (an automatic install marked it)
        return say(_("Couldn't start the download."), false)
    end
    Update.installing = true -- (one at a time: Update.run, an automatic install and the hub wait for this one)
    Net.hold("update")
    Update.holdOthers()
    -- No sleeping until GZreader restarts (the download, then installing):
    -- the dialog below swallows every tap, so nothing else tells the Kindle
    -- someone is there, and a Scribe went to sleep mid-update (2026-11-16).
    -- (With the bar: while it downloads and installs; not while it waits for Home, which can be hours of reading.)
    local Awake = require("gzreader_awake")
    local finished = false
    Awake.hold("update", { what = "update", still = function() return not finished end })
    local function ended()
        finished = true
        Update.installing = nil
        Awake.release("update")
    end
    local dialog, stopped
    if bar then
        local words, frac = Update.barWords(info, 0)
        Update.newBar(words, { frac = frac, button = _("Stop"), cancel_text = _("Stopping…"),
            on_cancel = function()
                stopped = true
                Log.info("update: download stopped")
                ffiutil.terminateSubProcess(pid)
            end })
    else
        -- Can't be closed (unlike book downloads): the update installs and
        -- restarts GZreader as soon as it's downloaded. Modal: keys don't reach
        -- the screens behind it either.
        dialog = ProgressbarDialog:new{
            title = T(_("Downloading GZreader %1…"), info.version),
            subtitle = _("GZreader restarts when it's installed. Please wait."),
            progress_max = info.size or (12 * 1024 * 1024), refresh_time_seconds = 2, -- source zips: ~9 MB
            dismissable = false,
            modal = true,
        }
        -- swallow every key and tap, so shortcuts can't act behind it either
        local Input = require("device").input
        local GestureRange = require("ui/gesturerange")
        dialog.key_events = { Swallow = { { Input.group.Any } } }
        dialog.ges_events = { Swallow = { GestureRange:new{ ges = "tap", range = dialog.dimen } } }
        dialog.onSwallow = function() return true end
        dialog:show()
    end
    -- installs what's downloaded, then restarts GZreader
    local installing_now = false
    local function install()
        if installing_now then return end
        installing_now = true
        Update._ready, Update.readyBar = nil, nil
        if finished then -- (it waited for Home: awake again till the restart)
            finished = false
            Awake.hold("update", { what = "update", still = function() return not finished end })
        end
        local busy
        if bar then
            Update.barNow(T(_("Installing GZreader %1…"), info.version))
        else
            busy = InfoMessage:new{ text = _("Installing… Please wait."), timeout = 0, dismissable = false, modal = true }
            UIManager:show(busy)
            UIManager:forceRePaint()
        end
        local ok, err = Update.apply(zip, { source = info.source, version = info.version, stage = elsewhere and work or nil })
        os.remove(zip)
        if busy then UIManager:close(busy) end
        if not ok then
            ended()
            Log.err("update failed:", err)
            return say(T(_("Update failed, nothing was changed:\n%1"), tostring(err)), false)
        end
        Update.state = { has_update = false, latest = info.version }
        -- (the bar: till the restart, 23 s at most below)
        say(T(_("GZreader %1 installed. Restarting…"), info.version), true, bar and 30 or 2)
        -- (not in the middle of a request to Grimmory: a new login it brings
        -- back would be lost; 20 s at most)
        local waited, book_closed = 0, false
        local function restart()
            if not book_closed then
                book_closed = true
                if Update.closeBook() then return UIManager:scheduleIn(1, restart) end
            end
            local Async = package.loaded["gzreader_async"]
            if Async and (Async.busy or #(Async.queue or {}) > 0) and waited < 20 then
                waited = waited + 1
                return UIManager:scheduleIn(1, restart)
            end
            UIManager:restartKOReader()
        end
        UIManager:scheduleIn(2, restart)
    end
    local function poll()
        local size = lfs.attributes(zip, "size") or 0
        if dialog then
            dialog:reportProgress(math.min(size, info.size or (12 * 1024 * 1024)))
        elseif not stopped and Update.bar and not Update.bar.closed then
            Update.bar:set(Update.barWords(info, size))
        end
        if not ffiutil.isSubProcessDone(pid) then return UIManager:scheduleIn(1, poll) end
        if dialog then UIManager:close(dialog) end
        Net.release("update")
        Update.releaseOthers() -- (installing needs no network; a restart waits for them, 20 s at most)
        local res = ffiutil.readAllFromFD(fd)
        if stopped then
            ended()
            os.remove(zip)
            return Update.closeBar()
        end
        if res ~= "ok" then
            ended()
            os.remove(zip)
            return say(T(_("Download failed: %1"), res), false)
        end
        local final_size = lfs.attributes(zip, "size") or 0
        if info.size and final_size ~= info.size then
            ended()
            os.remove(zip)
            Log.warn("update download size", final_size, "expected", info.size)
            return say(_("The download was incomplete. Try again."), false)
        end
        if not bar then return install() end
        -- (downloaded: the Kindle may sleep while it waits for Home; Update.installing stays, so no second one starts)
        finished = true
        Awake.release("update")
        Update.installWhenQuiet(info, install)
    end
    UIManager:scheduleIn(1, poll)
end

--- GZreader's own changelog (gzreader_changelog.lua), newest first.
function Update.showChangelog()
    local ok, log = pcall(require, "gzreader_changelog")
    local parts = {}
    for _i, entry in ipairs(ok and log or {}) do
        parts[#parts + 1] = "GZreader " .. entry.version .. (entry.date and ("  (" .. entry.date .. ")") or "")
        for _j, line in ipairs(entry.changes or {}) do
            parts[#parts + 1] = "  • " .. require("gzreader_whatsnew").text(line)
        end
        parts[#parts + 1] = ""
    end
    parts[#parts + 1] = T(_("Full release notes: %1"), Update.pageUrl())
    local TextViewer = require("ui/widget/textviewer")
    UIManager:show(TextViewer:new{ title = _("GZreader changelog"), text = table.concat(parts, "\n") })
end

--- Test builds on or off: the next check looks at the other source at once.
function Update.setBeta(on)
    G_reader_settings:saveSetting("gzreader_update_beta", on and true or false)
    G_reader_settings:saveSetting("gzreader_update_last_check", 0)
    G_reader_settings:delSetting("gzreader_update_latest")
    Update.state = { has_update = false }
    Log.info("update: test builds", on and "on" or "off")
end

--- Menu items (used for ZenOS's Settings → Updates section and the Grimmory menu).
function Update.menuItems()
    return {
        {
            text_func = function()
                if Update.state.has_update and Update.state.latest then
                    return T(_("Update available: GZreader %1"), Update.state.latest)
                end
                return T(_("Check for updates (installed %1)"), Update.currentVersion())
            end,
            keep_menu_open = true,
            callback = function() Update.run() end,
        },
        {
            text = _("Check automatically once a day"),
            checked_func = function() return Update.autoCheckEnabled() end,
            callback = function() G_reader_settings:flipNilOrTrue("gzreader_update_auto") end,
        },
        {
            id = "auto_install",
            text = _("Install updates automatically"),
            help_text = _("When a check finds an update, GZreader downloads and installs it and restarts by itself, without asking. Only while Home or the Downloads tab is on screen: never in a book, in another tab, or while something downloads or plays. Needs Check automatically once a day."),
            enabled_func = function() return Update.autoCheckEnabled() end,
            checked_func = function() return Update.autoInstallEnabled() end,
            callback = function()
                Update.setAutoInstall(not Update.autoInstallEnabled())
                -- (changed here, by hand: the device hub, when joined, is told at the next check-in)
                pcall(function()
                    local fm = require("apps/filemanager/filemanager").instance
                    local gz = fm and fm.gzreader
                    if gz then require("gzreader_hub").changed(gz, "auto_update") end
                end)
            end,
        },
        {
            text = _("Test builds"),
            help_text = _("Get test builds instead of releases: what's waiting to be tried, before it's released. They update over Wi-Fi like releases. Turn it off to go back to releases: the next release is then offered."),
            checked_func = function() return Update.betaEnabled() end,
            callback = function() Update.setBeta(not Update.betaEnabled()) end,
        },
        {
            text = _("Changelog"),
            keep_menu_open = true,
            callback = function() Update.showChangelog() end,
        },
        {
            text_func = function()
                return T(_("Update source: %1"), "github.com/" .. Update.REPO .. (Update.betaEnabled() and " (test builds)" or ""))
            end,
            enabled = false,
        },
    }
end

return Update
