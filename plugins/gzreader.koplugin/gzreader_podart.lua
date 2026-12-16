--[[
Podcast pictures (a show's artwork, an episode's), kept small.

A feed's artwork is whatever its publisher uploaded: often 3000 × 3000, and
one episode's was a 20 MB press photograph. Drawn as it came, the player
decoded it on every repaint: 22 seconds each on a Scribe Colorsoft, the
Kindle frozen meanwhile (2026-12-14). So a picture is only ever drawn from a
small JPEG (Art.MAX a side), made once in a background process straight
after its download; a picture that isn't small yet isn't drawn (the frame
with the name stands in) and is made small in the background, once.

Beside a small picture: <file>.ok. One that couldn't be had or read:
<file>.no (tried again after Art.RETRY).
]]

local lfs = require("libs/libkoreader-lfs")
local Log = require("gzreader_log")

local Art = {
    MAX = 360,             -- a side, px: a tile and the Listening page's picture
    SMALL = 150 * 1024,    -- a file this small without its mark is drawn as it is (one fetched before this)
    BIG = 24 * 1024 * 1024, -- more than this isn't read at all
    RETRY = 24 * 3600,
    trying = {},           -- [file] = true: being fetched or made small now
}

local function Async() return require("gzreader_async") end

--- The size a w × h picture is made to fit `max` a side (pure): never larger than it was.
function Art.fit(w, h, max)
    w, h = tonumber(w) or 0, tonumber(h) or 0
    if w < 1 or h < 1 then return nil end
    if w <= max and h <= max then return w, h end
    local k = max / math.max(w, h)
    return math.max(1, math.floor(w * k + 0.5)), math.max(1, math.floor(h * k + 0.5))
end

local function mark(file, what)
    local f = io.open(file .. "." .. what, "w")
    if f then f:write(tostring(os.time())); f:close() end
end

--- (a background process) The picture at `src` written small to `out` (a JPEG). true when done.
function Art.shrink(src, out, max)
    local size = lfs.attributes(src, "size") or 0
    if size < 1 or size > Art.BIG then return false end
    local RenderImage = require("ui/renderimage")
    local ok, bb = pcall(RenderImage.renderImageFile, RenderImage, src, false)
    if not ok or type(bb) ~= "cdata" then return false end
    local w, h = Art.fit(bb:getWidth(), bb:getHeight(), max or Art.MAX)
    if not w then bb:free(); return false end
    if w ~= bb:getWidth() or h ~= bb:getHeight() then bb = RenderImage:scaleBlitBuffer(bb, w, h, true) end
    local tmp = out .. ".small"
    local okw = bb:writeToFile(tmp, "jpg", 85)
    bb:free()
    if not okw or (lfs.attributes(tmp, "size") or 0) < 1 then os.remove(tmp); return false end
    if not os.rename(tmp, out) then os.remove(tmp); return false end
    mark(out, "ok")
    return true
end

--- (a background process) The picture at `url` fetched and written small to `out`. true when done.
function Art.download(url, out, max)
    local part = out .. ".part"
    local fh = io.open(part, "wb")
    if not fh then return false end
    local code = require("gzreader_api").rawRequest("GET", url, { headers = { ["Accept"] = "*/*" }, sink = require("ltn12").sink.file(fh),
        timeouts = { 10, 40 }, log_url = (url:gsub("[?#].*$", "")) })
    local done = code == 200 and Art.shrink(part, out, max)
    os.remove(part)
    if not done then mark(out, "no") end
    return done and true or false
end

--- Whether the picture at `file` is small (drawn without a wait).
function Art.ready(file)
    local size = lfs.attributes(file, "size")
    if not size or size < 1 then return false end
    return lfs.attributes(file .. ".ok", "mode") == "file" or size <= Art.SMALL
end

local function gaveUp(file)
    local at = lfs.attributes(file .. ".no", "modification")
    return at ~= nil and os.time() - at < Art.RETRY
end

--- What to do for the picture kept at `file` (pure but for the files): "ready"; "shrink" (it's
--- there, as it came); "fetch"; nil when there's nothing to do (no address, or tried lately).
function Art.todo(file, url)
    if Art.ready(file) then return "ready" end
    if gaveUp(file) then return nil end
    if lfs.attributes(file, "mode") == "file" then return "shrink" end
    if type(url) == "string" and url:match("^https?://") then return "fetch" end
    return nil
end

--- The pictures in `wanted` ({ { file =, url = }… }) that aren't here small yet, got in one
--- background process (fetched, or made small from what's there); on_done(n) when any arrived.
--- → how many it started on.
function Art.want(wanted, on_done)
    local jobs = {}
    for _i, wnt in ipairs(wanted or {}) do
        if not Art.trying[wnt.file] then
            local what = Art.todo(wnt.file, wnt.url)
            if what == "shrink" or what == "fetch" then
                Art.trying[wnt.file] = true
                jobs[#jobs + 1] = { file = wnt.file, url = wnt.url, what = what }
            end
        end
    end
    if #jobs == 0 then return 0 end
    Async().run(nil, function()
        local n = 0
        for _i, j in ipairs(jobs) do
            local ok
            if j.what == "shrink" then
                ok = Art.shrink(j.file, j.file)
                -- (one that can't be read is never drawn: it goes)
                if not ok then os.remove(j.file); mark(j.file, "no") end
            else
                ok = Art.download(j.url, j.file)
            end
            if ok then n = n + 1 end
        end
        return n
    end, function(n)
        for _i, j in ipairs(jobs) do Art.trying[j.file] = nil end
        n = tonumber(n) or 0
        Log.info("podcasts:", n, "of", #jobs, "pictures made ready")
        if n > 0 and on_done then on_done(n) end
    end, "podcast pictures")
    return #jobs
end

--- The picture's file when it can be drawn now; else nil (and it's got ready in the background).
function Art.file(file, url, on_done)
    if Art.ready(file) then return file end
    Art.want({ { file = file, url = url } }, on_done)
    return nil
end

return Art
