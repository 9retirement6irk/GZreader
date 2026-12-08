--[[--
Story guide: in a book from BookOrbit that has one, the quick panel's **Story guide** shows
BookOrbit's story guide for it (who's who, the places, the terms, how they're tied and what has
happened), up to your page and nothing after it.

- Only signed in to BookOrbit with its API key, for a book downloaded from it whose guide
  BookOrbit has; otherwise there's no tile.
- When such a book opens (Wi-Fi on, at most once a day per book): BookOrbit's status of the
  book's guide (GET /api/v1/books/{id}/story-guide?fileId=), and when there's a guide newer
  than the one kept, its file (GET …/story-guide/file?fileId=: needs BookOrbit's "Build story
  guides" permission on the account and the API key). Kept beside the book, in its .sdr folder,
  as bookorbit.storyguide; settings: gzreader_story_guide = { v = 2, checked, built, has }.
- Shown: the file read (gzreader_guidefile.lua), your place counted in its letters from the
  book's text up to your page, and what the guide says up to there. Nothing is sent anywhere.
]]

local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local Guide = {
    SETTING = "gzreader_story_guide",
    FILE = "bookorbit.storyguide",
    EVERY = 86400,
    MAX_BYTES = 2 * 1024 * 1024,
    TAIL = 1200, -- (the characters just before your place matched to the guide's spots)
    loaded = {}, -- path -> { at, guide }
}

local function lfs() return require("libs/libkoreader-lfs") end

--- Where the guide of the book at `path` is kept, and that folder.
function Guide.filePath(path)
    local ok, dir = pcall(function() return require("docsettings"):getSidecarDir(path) end)
    if not ok or type(dir) ~= "string" then dir = path:gsub("%.[^./]*$", "") .. ".sdr" end
    return dir .. "/" .. Guide.FILE, dir
end

--- The BookOrbit book behind `path`: id, its download entry; nil when not signed in to
--- BookOrbit with its API key, or the book isn't one of its downloads.
function Guide.bookFor(plugin, path)
    if type(plugin) ~= "table" or type(plugin.backend) ~= "function" or plugin:backend() ~= "bookorbit" then return nil end
    local api = plugin.api
    if not (api and api:isPaired() and type(api.hasApiKey) == "function" and api:hasApiKey()) then return nil end
    if type(plugin.entryForPath) ~= "function" or not path then return nil end
    local id, entry = plugin:entryForPath(path)
    if not id then return nil end
    return id, entry
end

local function kept(ui)
    local k = ui and ui.doc_settings and ui.doc_settings:readSetting(Guide.SETTING)
    if type(k) ~= "table" or k.v ~= 2 then k = { v = 2 } end -- (what an older GZreader kept here is dropped)
    return k
end

local function keep(ui, k)
    if ui and ui.doc_settings then ui.doc_settings:saveSetting(Guide.SETTING, k) end
end

---------------------------------------------------------------- asking BookOrbit (in the background process)

--- The book's guide from BookOrbit: { has, built }, and { saved = true } when a newer file was
--- saved to `dest`; { error = … } when it can't be had.
function Guide.fetch(api, id, file_id, built, dest)
    local q = file_id and ("?fileId=" .. tostring(file_id)) or ""
    local base = "/api/v1/books/" .. tostring(id) .. "/story-guide"
    local code, status = api:keyCall("GET", base .. q, { timeouts = { 8, 15 } })
    if code ~= 200 or type(status) ~= "table" then return { error = "status_http_" .. tostring(code) } end
    local info = type(status.guide) == "table" and status.guide or nil
    if not info then return { has = false } end
    local when = type(info.builtAt) == "string" and info.builtAt or "?"
    if when == built and lfs().attributes(dest, "mode") == "file" then return { has = true, built = when } end
    local tmp = dest .. ".part"
    local f = io.open(tmp, "wb")
    if not f then return { has = true, built = when, error = "cant_write" } end
    local to_file = require("ltn12").sink.file(f)
    local size = 0
    local function sink(chunk, err)
        if chunk then
            size = size + #chunk
            if size > Guide.MAX_BYTES then return nil, "too_big" end
        end
        return to_file(chunk, err)
    end
    local fcode = api:keyCall("GET", base .. "/file" .. q .. (q == "" and "?" or "&") .. "fixes=include", { sink = sink, timeouts = { 10, 60 } })
    if fcode ~= 200 then
        os.remove(tmp)
        return { has = true, built = when, error = fcode == 403 and "permission" or ("file_http_" .. tostring(fcode)) }
    end
    local r = io.open(tmp, "rb")
    local raw = r and r:read("*a") or ""
    if r then r:close() end
    local g, why = require("gzreader_guidefile").decode(raw)
    if not g then
        os.remove(tmp)
        return { has = true, built = when, error = "unreadable: " .. tostring(why) }
    end
    os.rename(tmp, dest)
    return { has = true, built = when, saved = true }
end

--- A book opened (main.lua): BookOrbit asked about its guide, at most once a day and only
--- with Wi-Fi on; the tile shows once the guide is kept.
function Guide.check(plugin, ui, force)
    local path = ui and ui.document and ui.document.file
    if not path or (ui.document.info and ui.document.info.has_pages) then return end
    local id, entry = Guide.bookFor(plugin, path)
    if not id then return end
    local k = kept(ui)
    local dest, dir = Guide.filePath(path)
    local have = lfs().attributes(dest, "mode") == "file"
    if not force and k.checked and os.time() - k.checked < Guide.EVERY and (have or k.has == false) then return end
    local ok_net, Net = pcall(require, "gzreader_net")
    if not (ok_net and Net.connected()) then return end
    if lfs().attributes(dir, "mode") ~= "directory" then lfs().mkdir(dir) end
    local file_id, built = entry and entry.file_id, k.built
    require("gzreader_async").run(plugin.api, function(api) return Guide.fetch(api, id, file_id, built, dest) end, function(res)
        if type(res) ~= "table" then return end
        if res.error and res.has == nil then
            Log.info("story guide: BookOrbit not asked:", tostring(res.error))
            return
        end
        k.checked, k.has = os.time(), res.has
        if res.has == false then
            os.remove(dest) -- (BookOrbit has none now: the one kept goes too)
            k.built = nil
            Guide.loaded[path] = nil
        elseif res.saved then
            k.built = res.built
            Guide.loaded[path] = nil
        end
        keep(ui, k)
        if res.error then
            Log.warn("story guide: BookOrbit has one, but it couldn't be downloaded:", res.error == "permission"
                and "the account and the API key need BookOrbit's Build story guides permission" or tostring(res.error))
        else
            Log.info("story guide:", res.has and ("BookOrbit's, built " .. tostring(res.built) .. (res.saved and ", downloaded" or ", kept"))
                or "none on BookOrbit")
        end
    end, "story guide", { nice = true })
end

---------------------------------------------------------------- showing it

--- The kept guide of `path`, read once (and again when the file changed); nil, why.
function Guide.load(path)
    local file = Guide.filePath(path)
    local mtime = lfs().attributes(file, "modification")
    if not mtime then return nil, "none" end
    local have = Guide.loaded[path]
    if have and have.at == mtime then return have.guide end
    local f = io.open(file, "rb")
    if not f then return nil, "unreadable" end
    local raw = f:read("*a")
    f:close()
    local g, why = require("gzreader_guidefile").decode(raw)
    if not g then return nil, why end
    Guide.loaded = { [path] = { at = mtime, guide = g } } -- (one book's at a time)
    return g
end

--- Can the tile be shown? (Signed in to BookOrbit with its API key, a book from it that
--- reflows, its guide kept.)
function Guide.available(plugin, ui)
    if type(ui) ~= "table" or not ui.document or (ui.document.info and ui.document.info.has_pages) then return false end
    local path = ui.document.file
    if not Guide.bookFor(plugin, path) then return false end
    return lfs().attributes(Guide.filePath(path), "mode") == "file"
end

--- Your place as the guide counts it: the spot (0-based), whether the text was matched to the
--- guide's spots (or only counted), and the letters before it.
function Guide.place(ui, g)
    local F = require("gzreader_guidefile")
    local doc = ui.document
    local start, here = doc:getPageXPointer(1), doc:getXPointer()
    local ok, text = pcall(function() return doc:getTextFromXPointers(start, here) end)
    text = ok and type(text) == "string" and text or ""
    local before = F.count(text)
    local tail = text:sub(-Guide.TAIL):gsub("^[\128-\191]+", "")
    local letter, matched = F.locate(g, before, F.letters(tail))
    return F.spotAt(g, letter), matched, before
end

local function about(g)
    local built = type(g.guide.builtOn) == "string" and g.guide.builtOn or nil
    return built and T(_("BookOrbit's story guide (built %1), up to your page. It can be wrong."), built)
        or _("BookOrbit's story guide, up to your page. It can be wrong.")
end

function Guide.show(plugin, ui)
    local UIManager = require("ui/uimanager")
    local InfoMessage = require("ui/widget/infomessage")
    local path = ui.document.file
    local g, why = Guide.load(path)
    if not g then
        Log.warn("story guide: the kept guide can't be read:", tostring(why))
        return UIManager:show(InfoMessage:new{ text = _("The story guide couldn't be read. It's downloaded again the next time the book opens with Wi-Fi on.") })
    end
    local note = InfoMessage:new{ text = _("Finding your place in the story guide…") }
    UIManager:show(note)
    if UIManager.forceRePaint then UIManager:forceRePaint() end
    local ok, spot, matched, letters = pcall(Guide.place, ui, g)
    UIManager:close(note)
    if not ok then
        Log.warn("story guide: place not found:", tostring(spot))
        spot, matched = -1, false
    end
    local F = require("gzreader_guidefile")
    local view = F.view(g, spot)
    local where = {}
    pcall(function()
        local page, total = ui.document:getCurrentPage(), ui.document:getPageCount()
        if page and total and total > 0 then where[#where + 1] = T(_("Up to %1%"), math.floor(page * 100 / total + 0.5)) end
        local chapter = ui.toc and ui.toc:getTocTitleByPage(page)
        if type(chapter) == "string" and chapter ~= "" then where[#where + 1] = chapter end
    end)
    Log.info("story guide: shown at spot", spot, matched and "(matched)" or "(counted)", "after", tostring(letters), "letters;",
        #view.people, "people,", #view.summaries, "summaries; fixes", view.fixes.applied, "applied,", view.fixes.skipped, "left out")
    local viewer
    viewer = require("ui/widget/textviewer"):new{
        title = _("Story guide"),
        text = F.render(view, #where > 0 and table.concat(where, " \u{00B7} ") or nil, about(g)),
        buttons_table = { { { text = _("Close"), callback = function() UIManager:close(viewer) end } } },
        add_default_buttons = false,
    }
    UIManager:show(viewer)
    return viewer
end

--- The quick panel's tile in a book (nil unless BookOrbit has a guide for it, kept here).
function Guide.tile(plugin, ui)
    if not Guide.available(plugin, ui) then return nil end
    return { id = "storyguide", icon = "storyguide", label = _("Story guide"), run = function() Guide.show(plugin, ui) end }
end

return Guide
