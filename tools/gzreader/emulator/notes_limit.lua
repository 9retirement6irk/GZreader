-- The Notes tab when the pictures of the notes it shows don't fit the
-- attachment limit (Settings → Notes → Attachment storage limit).
-- Each picture that arrived pushed out another the page was showing; the tab
-- was drawn again for the one that came, asked again for the one that went,
-- and so on for as long as Wi-Fi was up (the owner's Scribe Colorsoft,
-- 2026-12-21: the same eleven pictures downloaded every twelve seconds).
--   demo/mock_memos.py 18090 --sample --pictures 12 1500   (12 notes with a 1.5 MB picture each)
--   GZ_EMU_MODEL=scribe (or pw3, kt; k3 for the pages a Kindle with keys turns) run.sh notes_limit.lua <out>
-- It sets the limit to 10 MB, opens the tab, lets it settle, and then watches
-- it for 20 seconds: what's downloaded, removed and drawn meanwhile.
-- Writes <out>/notes-limit-checks.txt.
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function note(what) lines[#lines + 1] = "     " .. what end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function Notes() return require("gzreader_notes") end
local lfs = require("libs/libkoreader-lfs")

local LIMIT_MB = 10
local downloads, removed, lost = 0, 0, 0 -- (downloads started; files removed for the limit; of them, pictures the page was showing)

-- The picture files of the notes the board has on its page now: { [path] = true }, and how many.
local function pageFiles()
    local N, Memos = Notes(), require("gzreader_memos")
    local b = N.board
    local out, n = {}, 0
    if b and b._gz_files then
        -- (as the board itself keeps them: any layout, with keys or touch)
        for path in pairs(b._gz_files) do
            out[path] = true
            n = n + 1
        end
        return out, n
    end
    -- (a build from before it did: the notes its columns show)
    local a = b and b._gz_ahead
    if not (a and a.first and a.last) then return out, 0 end
    for i = a.first, a.last do
        local e = b.item_table[i]
        local att = e and e.memo and N.pictureAttachments(e.memo)[1]
        if att then
            out[Memos.filePath(att)] = true
            n = n + 1
        end
    end
    return out, n
end
local function here(files)
    local n = 0
    for path in pairs(files) do if lfs.attributes(path, "mode") == "file" then n = n + 1 end end
    return n
end
local function storedMB()
    return select(2, Notes().storage()) / 1048576
end

add({ fn = function()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
end, after = 6 })
add({ fn = function(E)
    local N = Notes()
    E.say("connect ->", tostring(N.connect(plugin(), "127.0.0.1:18090", "memos-test-token")))
    if N.connect_menu then UIM():close(N.connect_menu, "full"); N.connect_menu = nil end
    N.prefs(plugin()).files_mb = LIMIT_MB
    -- (nothing kept from an earlier run)
    local dir = require("gzreader_memos").filesDir()
    for name in lfs.dir(dir) do if name ~= "." and name ~= ".." then os.remove(dir .. "/" .. name) end end
    -- downloads started for the tab
    local Async = require("gzreader_async")
    local run = Async.run
    Async.run = function(client, job, done, label, ...)
        if label == "notes: attachment" then downloads = downloads + 1 end
        return run(client, job, done, label, ...)
    end
    -- what the limit removes, and whether the page was showing it
    local prune = N.pruneFiles
    N.pruneFiles = function(...)
        local files = pageFiles()
        local before = here(files)
        local n = prune(...)
        removed = removed + (tonumber(n) or 0)
        lost = lost + (before - here(files))
        return n
    end
    N.show(plugin())
end, after = 30 })

local first = {}
add({ fn = function(E)
    local N = Notes()
    local files, n = pageFiles()
    first = { downloads = downloads, removed = removed, lost = lost, gen = N.image_gen, on_page = n, here = here(files), mb = storedMB() }
    E.say(string.format("settled? %d downloads, %d removed (%d of them on the page), %d draws, %d of %d of the page's pictures here, %.1f MB kept",
        downloads, removed, lost, N.image_gen, first.here, n, first.mb))
    check(n >= 4, "the page has notes with big pictures (" .. n .. ")")
    check(first.here == n, "every picture of the page is on the Kindle (" .. first.here .. " of " .. n .. ")")
    check(lost == 0, "none of the page's pictures was removed for the limit (" .. lost .. " were)")
    note(string.format("after 30 s: %d downloads started, %d files removed for the limit, the board drawn %d times, %.1f MB kept (limit %d MB)",
        downloads, removed, N.image_gen, first.mb, LIMIT_MB))
end, after = 20 })
add({ shot = "notes-limit" })
add({ fn = function(E)
    local N = Notes()
    local files, n = pageFiles()
    E.say(string.format("20 s on: %d downloads, %d removed (%d on the page), %d draws, %d of %d here, %.1f MB kept",
        downloads, removed, lost, N.image_gen, here(files), n, storedMB()))
    check(downloads == first.downloads, "the tab left alone for 20 s: nothing more is downloaded (" .. (downloads - first.downloads) .. " more)")
    check(N.image_gen == first.gen, "…it isn't drawn again (" .. (N.image_gen - first.gen) .. " more draws)")
    check(removed == first.removed, "…and nothing more is removed (" .. (removed - first.removed) .. " more)")
    check(here(files) == n, "…its pictures all still there (" .. here(files) .. " of " .. n .. ")")
    check(downloads <= 14, "each picture downloaded once (" .. downloads .. " downloads for 12 big pictures and the sample's one)")
    note(string.format("in all: %d downloads started, %d files removed for the limit, the board drawn %d times, %.1f MB kept (limit %d MB)",
        downloads, removed, N.image_gen, storedMB(), LIMIT_MB))
    local f = io.open(E.out .. "/notes-limit-checks.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
    for _i, l in ipairs(lines) do E.say("check", l) end
end, after = 0.5 })
return s
