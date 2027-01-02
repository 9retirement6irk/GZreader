-- Use the single low-priority local worker, never a network job. An invite
-- check or a draft may already be using it. Don't run the work inline then.
local Work = {}
local lfs = require("libs/libkoreader-lfs")
local Awake = require("gzreader_awake")
local UIManager = require("ui/uimanager")

local function stamp(path)
    local a = lfs.attributes(path)
    return a and a.size .. "/" .. a.modification .. "/" .. tostring(a.ino)
end

function Work.run(path, fn, done, current)
    local source = stamp(path)
    if not source then return done(nil, "book missing") end
    local job = {}
    Awake.hold(job, { what = "preparing narration" })
    local retries = 0
    local try
    local function finish(result, why)
        if current and not current() then
            Awake.release(job)
            return
        end
        if stamp(path) ~= source then
            result, why = nil, "book changed"
        elseif why == "busy" and retries < 30 then
            retries = retries + 1
            UIManager:scheduleIn(2, try)
            return
        end
        Awake.release(job)
        done(result, why)
    end
    try = function()
        if (current and not current()) or stamp(path) ~= source then return finish(nil, "book changed") end
        require("gzreader_async").background(fn, finish, "preparing narration", { timeout = 1800 })
    end
    try()
end

return Work
