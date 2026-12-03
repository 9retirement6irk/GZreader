--[[
GZreader's English dictionary: a download of its own, no longer inside the
packages (the owner, 2026-12-01). Open English WordNet as StarDict, in
gzreader-dictionary.zip (tools/gzreader/make-dictionary.sh). Unpacked into
KOReader's data/dict/oewn it's a dictionary like any other.

Where it's downloaded from, the first that has it (the owner, 2026-12-02: "put
it there too", where the paper and sticker packs are):
1. the device hub this Kindle is joined to (/api/v1/dictionary/: the hub
   fetches it from GZreader's site once and keeps it, hub/gzhub/dictionary.py);
2. GZreader's site, beside the packs: docs/dictionary/ (index.json and the zip;
   a test build reads the beta branch's copy, as packs do: gzreader_packs.lua);
3. the "updates" branch (dictionary.json and the zip, publish-dictionary.sh).
Whichever it comes from, its size and SHA-256 must be what the list says
(the hash through the Kindle's own libcrypto: quick even on a Kindle 3).

- Settings → Reader → Highlight / Lookup → Dictionary: Download, or Remove.
- Looking up a word with no dictionary at all: a window offers it (Download,
  Not now) instead of KOReader's "No dictionaries installed…", and the word is
  looked up as soon as it's here. A Kindle without Wi-Fi is told to add it
  with the sync page (gzreader_usbsync.lua takes in what the page brings).
- Kindles that had it inside an earlier package keep it: nothing removes it.

It comes over HTTPS with the certificate checked (GitHub's: gzreader_update.get;
the hub's, its answers signed: gzreader_hub.lua), and only the dictionary's own
file names are unpacked.
]]

local Log = require("gzreader_log")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local T = require("ffi/util").template

local Dict = {
    FOLDER = "oewn",
    FILE = "gzreader-dictionary.zip",
    JSON = "dictionary.json",
    MAX_ZIP = 40 * 1024 * 1024,
    -- (the files there may be: the zip's, and an uncompressed .dict a package of old had)
    NAMES = { ["oewn.ifo"] = true, ["oewn.idx"] = true, ["oewn.syn"] = true, ["oewn.dict.dz"] = true, ["README.txt"] = true },
    SNOOZE = 24 * 3600, -- (after Not now: a day of a short note instead of the window)
    SIZE_TEXT = "9 MB",
    -- GZreader's site (GitHub Pages: docs/dictionary), and a test build's (the beta branch's docs)
    SITE = "https://9retirement6irk.github.io/GZreader/dictionary",
    TEST_SITE = "https://raw.githubusercontent.com/9retirement6irk/GZreader/beta/docs/dictionary",
    LIST = "index.json",
}

local function isFile(p) return lfs.attributes(p, "mode") == "file" end
local function isDir(p) return lfs.attributes(p, "mode") == "directory" end
local function rmTree(p)
    if isDir(p) then
        for e in lfs.dir(p) do
            if e ~= "." and e ~= ".." then rmTree(p .. "/" .. e) end
        end
        lfs.rmdir(p)
    else
        os.remove(p)
    end
end

--- KOReader's dictionaries folder (data/dict), as ReaderDictionary finds it.
function Dict.dataDir()
    if Dict.DATA then return Dict.DATA end
    local set = G_defaults and G_defaults:readSetting("STARDICT_DATA_DIR") or os.getenv("STARDICT_DATA_DIR")
    if set and set ~= "" then return set end
    return require("datastorage"):getDataDir() .. "/data/dict"
end

--- GZreader's dictionary's own folder.
function Dict.dir() return Dict.dataDir() .. "/" .. Dict.FOLDER end

--- Whether GZreader's dictionary is on this device.
function Dict.here()
    local d = Dict.dir()
    return isFile(d .. "/oewn.ifo") and isFile(d .. "/oewn.idx") and (isFile(d .. "/oewn.dict.dz") or isFile(d .. "/oewn.dict"))
end

--- Whether any dictionary is (an .ifo in data/dict or a folder of it).
function Dict.anyHere()
    local base = Dict.dataDir()
    if not isDir(base) then return false end
    for e in lfs.dir(base) do
        if e:match("%.ifo$") then return true end
        if e ~= "." and e ~= ".." and isDir(base .. "/" .. e) then
            for f in lfs.dir(base .. "/" .. e) do if f:match("%.ifo$") then return true end end
        end
    end
    return false
end

--- Its version (dictionary.json's, kept beside it), or nil.
function Dict.version()
    local fh = io.open(Dict.dir() .. "/.version", "rb")
    if not fh then return nil end
    local v = fh:read("*l")
    fh:close()
    return v and v:match("^[%w._-]+$") or nil
end

--- dictionary.json, from the updates branch (at its commit now, as the updater
--- reads it): { version, size, file } or nil, err.
function Dict.info()
    local Update = require("gzreader_update")
    local ref = Update.betaRef()
    local code, body, err = Update.get(Update.betaUrl(Dict.JSON, ref), nil, "application/json")
    if type(code) ~= "number" then return nil, "unreachable", err end
    if code ~= 200 then return nil, "http_" .. code end
    local ok, j = pcall(require("gzreader_json").decode, body or "")
    if not ok or type(j) ~= "table" or type(j.version) ~= "string" or not j.version:match("^[%w._-]+$")
            or type(j.size) ~= "number" or j.size <= 0 or j.size > Dict.MAX_ZIP or j.file ~= Dict.FILE then
        return nil, "bad_info"
    end
    local sha = type(j.sha256) == "string" and #j.sha256 == 64 and j.sha256:match("^[0-9a-f]+$") and j.sha256 or nil
    return { version = j.version, size = j.size, file = j.file, sha256 = sha, url = Update.betaUrl(j.file, ref) }
end

--- The site's folder for this build (GZ_DICT_SITE: tests and the emulator).
function Dict.site()
    local env = os.getenv("GZ_DICT_SITE")
    if env and env ~= "" then return (env:gsub("/+$", "")) end
    local ok, version = pcall(function() return require("gzreader_update").currentVersion() end)
    if ok and type(version) == "string" and version:find("-beta.", 1, true) then return Dict.TEST_SITE end
    return Dict.SITE
end

--- The site's or the hub's list, checked: { version, size, sha256, file } or nil.
function Dict.parseList(text)
    local ok, j = pcall(require("gzreader_json").decode, type(text) == "string" and text or "")
    if not ok or type(j) ~= "table" or type(j.version) ~= "string" or not j.version:match("^[%w._-]+$")
            or type(j.size) ~= "number" or j.size <= 0 or j.size > Dict.MAX_ZIP or j.file ~= Dict.FILE
            or type(j.sha256) ~= "string" or not j.sha256:match("^[0-9a-f]+$") or #j.sha256 ~= 64 then
        return nil
    end
    return { version = j.version, size = j.size, sha256 = j.sha256, file = j.file }
end

--- The plugin (for the hub this Kindle is joined to), at Home or in a book.
function Dict.plugin()
    local okf, FM = pcall(require, "apps/filemanager/filemanager")
    if okf and FM.instance and FM.instance.gzreader then return FM.instance.gzreader end
    local okr, RUI = pcall(require, "apps/reader/readerui")
    return okr and RUI.instance and RUI.instance.gzreader or nil
end

--- Where it can come from, in order: { name, info() -> info or nil, err; fetch(info, path) -> true or nil, err }.
function Dict.sources(plugin)
    local out = {}
    local okp, Packs = pcall(require, "gzreader_packs")
    if plugin and okp and Packs.fromHub(plugin) then
        local Hub = require("gzreader_hub")
        local st = plugin.store.hub
        local server, who = st.server, { id = st.id, token = st.token }
        out[#out + 1] = { name = "hub",
            info = function()
                local code, _, text = Hub.request("GET", server, "/api/v1/dictionary/" .. Dict.LIST, nil, who)
                if type(code) ~= "number" then return nil, "unreachable" end
                if code ~= 200 then return nil, "http_" .. code end
                local info = Dict.parseList(text)
                if not info then return nil, "bad_info" end
                return info
            end,
            fetch = function(info, path)
                -- (a big answer: minutes allowed; signed like every answer of the hub's)
                local code, _, text = Hub.request("GET", server, "/api/v1/dictionary/" .. info.file, nil, who, 300)
                if type(code) ~= "number" then return nil, "unreachable" end
                if code ~= 200 then return nil, "http_" .. code end
                local fh = io.open(path, "wb")
                if not fh then return nil, "write" end
                fh:write(text or "")
                fh:close()
                return true
            end }
    end
    local Update = require("gzreader_update")
    local site = Dict.site()
    out[#out + 1] = { name = "site",
        info = function()
            local code, body, err = Update.get(site .. "/" .. Dict.LIST, nil, "application/json")
            if type(code) ~= "number" then return nil, "unreachable", err end
            if code ~= 200 then return nil, "http_" .. code end
            local info = Dict.parseList(body)
            if not info then return nil, "bad_info" end
            return info
        end,
        fetch = function(info, path)
            local code, _, err = Update.get(site .. "/" .. info.file, path)
            if type(code) ~= "number" then return nil, "unreachable", err end
            if code ~= 200 then return nil, "http_" .. code end
            return true
        end }
    out[#out + 1] = { name = "updates branch",
        info = function() return Dict.info() end,
        fetch = function(info, path)
            local code, _, err = Update.get(info.url, path)
            if type(code) ~= "number" then return nil, "unreachable", err end
            if code ~= 200 then return nil, "http_" .. code end
            return true
        end }
    return out
end

--- Whether the file at `path` is `info`'s: its size, and its SHA-256 when the list gives one.
function Dict.matches(path, info)
    if lfs.attributes(path, "size") ~= info.size then return false, "incomplete" end
    if not info.sha256 then return true end
    local fh = io.open(path, "rb")
    if not fh then return false, "incomplete" end
    local data = fh:read("*a")
    fh:close()
    local ok, sum = pcall(function() local S = require("gzreader_spake"); return S.hex(S.sha256(data)) end)
    if not ok then return false, "no_hash" end
    if sum ~= info.sha256 then return false, "not_intact" end
    return true
end

--- Unpacks the dictionary from `zip` (only its own files) into its folder,
--- in place of one there. Returns true, or nil, err (nothing changed then).
function Dict.install(zip, version)
    local Archiver = require("ffi/archiver")
    local base = Dict.dataDir()
    if not isDir(base) then
        local parent = base:match("^(.*)/[^/]+$")
        if parent and not isDir(parent) then lfs.mkdir(parent) end
        lfs.mkdir(base)
    end
    local new = base .. "/." .. Dict.FOLDER .. ".new"
    rmTree(new)
    lfs.mkdir(new)
    local reader = Archiver.Reader:new()
    if not reader:open(zip) then rmTree(new); return nil, "not_a_zip" end
    local n = 0
    for entry in reader:iterate() do
        local name = entry.mode == "file" and entry.path:match("^" .. Dict.FOLDER .. "/([^/]+)$")
        if name and Dict.NAMES[name] then
            if not reader:extractToPath(entry.path, new .. "/" .. name) then
                reader:close(); rmTree(new); return nil, "unpack"
            end
            n = n + 1
        end
    end
    reader:close()
    local fh = io.open(new .. "/oewn.ifo", "rb")
    local ifo = fh and fh:read("*a") or ""
    if fh then fh:close() end
    if not (ifo:find("StarDict's dict ifo file", 1, true) and ifo:find("\nbookname=", 1, true) and isFile(new .. "/oewn.idx")
            and isFile(new .. "/oewn.dict.dz")) then
        rmTree(new)
        return nil, "not_the_dictionary"
    end
    if version then
        local vf = io.open(new .. "/.version", "wb")
        if vf then vf:write(version, "\n"); vf:close() end
    end
    rmTree(Dict.dir())
    if not os.rename(new, Dict.dir()) then rmTree(new); return nil, "write" end
    Log.info("dictionary: installed", tostring(version or "?"), n, "files")
    return true
end

--- Downloads and installs it (blocking; with Wi-Fi up), from the first source that has it whole
--- (Dict.sources). Returns true, or nil, err (the last source's).
function Dict.download(plugin)
    local Update = require("gzreader_update")
    local base = Dict.dataDir()
    local parent = base:match("^(.*)/[^/]+$") or base
    local zip = base .. "/.gzreader-dictionary.zip"
    local last = "unreachable"
    for _i, src in ipairs(Dict.sources(plugin or Dict.plugin())) do
        local info, err = src.info()
        if not info then
            Log.info("dictionary: not from the", src.name .. ":", tostring(err))
            last = err or last
        else
            local free = Update.freeSpace(isDir(base) and base or parent)
            -- (the zip and what's in it, side by side for a moment)
            if free and free < info.size * 2.5 then return nil, "no_room" end
            if not isDir(base) then lfs.mkdir(base) end
            os.remove(zip)
            local got, ferr = src.fetch(info, zip)
            local ok, why = false, ferr
            if got then ok, why = Dict.matches(zip, info) end
            if ok then
                Log.info("dictionary: downloaded from the", src.name, info.version)
                local done, ierr = Dict.install(zip, info.version)
                os.remove(zip)
                return done, ierr
            end
            os.remove(zip)
            Log.info("dictionary: from the", src.name, "failed:", tostring(why))
            last = why or last
        end
    end
    return nil, last
end

--- Takes GZreader's dictionary off this device.
function Dict.remove()
    rmTree(Dict.dir())
    Log.info("dictionary: removed")
    Dict.reload()
end

--- KOReader looks for the dictionaries again (in the book open now, else at the next one).
function Dict.reload(ui)
    local ok, RD = pcall(require, "apps/reader/modules/readerdictionary")
    if not ok or type(RD) ~= "table" or not RD.forgetDictionaries then return end
    if not ui then
        local okr, ReaderUI = pcall(require, "apps/reader/readerui")
        ui = okr and ReaderUI and ReaderUI.instance or nil
    end
    pcall(RD.forgetDictionaries, ui and ui.dictionary or nil)
end

--- What went wrong, for the screen.
function Dict.why(err)
    if err == "unreachable" then return _("Couldn't reach GitHub or your hub for the dictionary. Check the Wi-Fi and try again.") end
    if err == "not_intact" then return _("The dictionary didn't come through intact, so it wasn't added. Try again.") end
    if err == "no_room" then return _("There isn't room for the dictionary: it needs about 25 MB free while it's downloaded.") end
    if err == "incomplete" then return _("The dictionary didn't download completely. Try again.") end
    return T(_("The dictionary couldn't be downloaded (%1). Try again later."), tostring(err))
end

--- Whether this device can't use Wi-Fi (the sync page brings the dictionary there).
function Dict.noWifi()
    local ok, Net = pcall(require, "gzreader_net")
    return ok and Net.noWifi() or false
end

Dict.SYNC_TEXT = _("Add it from a computer instead: plug the Kindle in, open GZreader's sync page (9retirement6irk.github.io/GZreader/sync), and on its Sync tab tick “Add the English dictionary”.")

--- Downloads it with a window saying so; `after()` once it's here.
function Dict.downloadNow(ui, after)
    local UIManager = require("ui/uimanager")
    local InfoMessage = require("ui/widget/infomessage")
    if Dict.noWifi() then
        UIManager:show(InfoMessage:new{ text = _("This Kindle has no Wi-Fi.") .. "\n\n" .. Dict.SYNC_TEXT })
        return
    end
    local function go()
        local msg = InfoMessage:new{ text = T(_("Downloading the dictionary (%1)…\nThis takes a minute or two."), Dict.SIZE_TEXT) }
        UIManager:show(msg)
        UIManager:forceRePaint()
        UIManager:nextTick(function()
            local ok, err = Dict.download()
            UIManager:close(msg)
            if ok then
                Dict.reload(ui)
                G_reader_settings:delSetting("gzreader_dictionary_snooze")
                if after then after() else UIManager:show(InfoMessage:new{ text = _("The dictionary is on this device now."), timeout = 3 }) end
            else
                UIManager:show(InfoMessage:new{ text = Dict.why(err) })
            end
        end)
    end
    local NetworkMgr = require("ui/network/manager")
    NetworkMgr:runWhenOnline(go)
end

--- The window when a word is looked up and there's no dictionary at all.
--- `again()` looks the word up once it's here; `closed()` when it isn't.
function Dict.offer(ui, again, closed)
    local UIManager = require("ui/uimanager")
    local InfoMessage = require("ui/widget/infomessage")
    local snoozed = tonumber(G_reader_settings:readSetting("gzreader_dictionary_snooze"))
    if snoozed and os.time() - snoozed < Dict.SNOOZE and os.time() >= snoozed then
        UIManager:show(InfoMessage:new{ text = _("There's no dictionary on this device. Settings → Reader → Highlight / Lookup → Dictionary downloads it."),
            timeout = 4 })
        if closed then closed() end
        return
    end
    if Dict.noWifi() then
        UIManager:show(InfoMessage:new{ text = _("The dictionary isn't on this Kindle yet.") .. "\n\n" .. Dict.SYNC_TEXT,
            dismiss_callback = closed })
        return
    end
    local ConfirmBox = require("ui/widget/confirmbox")
    UIManager:show(ConfirmBox:new{
        text = T(_("The dictionary isn't on this device yet.\n\nIt's a %1 download (Open English WordNet), kept for reading offline."), Dict.SIZE_TEXT),
        ok_text = _("Download"),
        cancel_text = _("Not now"),
        ok_callback = function() Dict.downloadNow(ui, again) end,
        cancel_callback = function()
            G_reader_settings:saveSetting("gzreader_dictionary_snooze", os.time())
            if closed then closed() end
        end,
    })
end

--- ReaderDictionary `rd` showing KOReader's "No dictionaries installed…" for `word`: the offer instead.
function Dict.offerFor(rd, word, _results, boxes, link, dict_close_callback)
    if rd.dismissLookupInfo then rd:dismissLookupInfo() end
    Dict.offer(rd.ui, function()
        -- (here now: the word looked up as it was)
        rd:onLookupWord(word, true, boxes, nil, link, dict_close_callback)
    end, function()
        if rd.highlight then pcall(function() rd.highlight:clear() end) end
        if dict_close_callback then dict_close_callback() end
    end)
end

--- In place of KOReader's "No dictionaries installed…" result: the offer. (GZreader's main.lua hooks it the same
--- way at a book's start without loading this module; this is for tests and anything without main.lua.)
function Dict.installHook()
    if Dict.hooked then return end
    local ok, RD = pcall(require, "apps/reader/modules/readerdictionary")
    if not ok or type(RD) ~= "table" or not RD.showDict then return end
    Dict.hooked = true
    local orig = RD.showDict
    function RD:showDict(word, results, ...)
        if type(results) == "table" and type(results[1]) == "table" and results[1].no_dictionary and not self.is_wiki then
            return Dict.offerFor(self, word, results, ...)
        end
        return orig(self, word, results, ...)
    end
end

--- Settings → Reader → Highlight / Lookup → Dictionary.
function Dict.settingsItem()
    return {
        text_func = function()
            return Dict.here() and _("Dictionary: on this device") or _("Dictionary: not downloaded")
        end,
        keep_menu_open = true,
        callback = function(touchmenu)
            local UIManager = require("ui/uimanager")
            local refresh = function() if touchmenu and touchmenu.updateItems then touchmenu:updateItems() end end
            if Dict.here() then
                local ConfirmBox = require("ui/widget/confirmbox")
                UIManager:show(ConfirmBox:new{
                    text = _("The English dictionary (Open English WordNet) is on this device, for looking up words while reading.\n\nRemove it? It can be downloaded again here, or brought with the sync page."),
                    ok_text = _("Remove"),
                    cancel_text = _("Keep"),
                    ok_callback = function() Dict.remove(); refresh() end,
                })
            else
                local ConfirmBox = require("ui/widget/confirmbox")
                UIManager:show(ConfirmBox:new{
                    text = T(_("The English dictionary isn't on this device. Download it (%1, Open English WordNet)? It's kept for looking up words offline.\n\nWithout Wi-Fi: %2"),
                        Dict.SIZE_TEXT, Dict.SYNC_TEXT),
                    ok_text = _("Download"),
                    ok_callback = function() Dict.downloadNow(nil, function() refresh(); require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
                        text = _("The dictionary is on this device now."), timeout = 3 }) end) end,
                })
            end
        end,
    }
end

return Dict
