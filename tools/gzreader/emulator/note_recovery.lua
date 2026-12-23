-- Run in a fresh Scribe emulator tree. No server needed. Close a regular
-- drawing before the pause timer, recover it, then save both pages offline.
local s = { start = 14 }
local function add(fn, after) s[#s + 1] = { fn = fn, after = after or 2 } end
local function manager() return require("ui/uimanager") end
local function screen()
    for _, w in ipairs(manager()._window_stack) do
        if w.widget.name == "gz_drawscreen" then return w.widget end
    end
end
local function check(E, ok, what) E.say("check", (ok and "ok   " or "FAIL ") .. what) end
local plugin, Draft, id, queued
add(function()
    for _, w in ipairs(manager()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then manager():close(w.widget) end
    end
    plugin = require("apps/filemanager/filemanager").instance.gzreader
    Draft = require("gzreader_drawdraft")
    plugin.store.memos = { server = "http://127.0.0.1:18090", token = "memos-test-token", prefix = "/api/v1", queue = {} }
    local Notes = require("gzreader_notes")
    Notes.sendSoon = function() end
    local enqueue = Notes.enqueue
    Notes.enqueue = function(...)
        assert(Draft.exists(id), "recovery copy removed before the editor queued the note")
        queued = enqueue(...)
        return queued
    end
    require("gzreader_drawscreen").show{ title = "Drawing", meta = { title = "Two pages" } }
end, 3)
add(function(E) E.pen({ { 400, 500 }, { 600, 560 }, { 700, 700 } }, 0.3) end)
add(function() screen():newPage() end)
add(function(E) E.pen({ { 450, 510 }, { 640, 570 }, { 780, 710 } }, 0.3) end, 0.5)
add(function(E)
    local d = screen()
    check(E, d._keep_planned ~= nil, "last stroke is still waiting for its pause")
    manager():close(d)
    id = d.draft_id
    local r = id and Draft.read(id)
    local drawing = require("gzreader_drawing")
    check(E, r and #r.pages == 2 and #drawing.liveElements(r.pages[1]) > 0
        and #drawing.liveElements(r.pages[2]) > 0, "both pages kept on unexpected close")
    Draft.asked = false
    Draft.check(plugin)
end)
add(function(E)
    local open = E.findText("Open it")
    check(E, open ~= nil, "the next start offers recovery")
    if open then E.tap({ open.x + math.floor(open.w / 2), open.y + math.floor(open.h / 2) }) end
end, 4)
add(function(E)
    local d = screen()
    check(E, d and #d.pages == 2 and d.draft_id == id and d.meta.title == "Two pages"
        and #d.sketch:live() > 0, "Open it restores the original pages, title and id without a paper picker")
    if d then d:done() end
end, 4)
add(function(E)
    check(E, queued and queued.op == "create" and #queued.drawings == 2
        and queued.content:find("Two pages", 1, true), "Done queues one note with two drawings")
    check(E, id and not Draft.exists(id) and #Draft.list() == 0, "no extra recovery copy after Done")
end)
return s
