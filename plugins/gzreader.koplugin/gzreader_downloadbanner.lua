--[[
Downloads' bar: the same strip across the top of the screen that printing has
(gzreader_printbanner.lua), for what's downloading: a book, an audiobook,
music, an audiobook being prepared. In place of the window that had to be
waited out or sent to the background: the Kindle is free meanwhile, and the
bar says what's coming, how far it is, and how many more wait.

  "Dune" · 41% of 8.1 MB · 2 more waiting                 [ Stop ]

- Its key stops the download it names (a book, music), or hides the bar for
  one that can't be stopped from here (an audiobook: the Downloads screen has
  it). A tap anywhere else on it: Stop, Hide the bar, All downloads, and the
  book queue emptied.
- A book that has arrived: "Downloaded …" with Open, for a few seconds.
- Hidden, it stays away until everything going now is done.

It follows gzreader_tasks.lua's list (Tasks.changed and its tick call
DB.update), so anything that list knows shows here. Touch screens only: its
key is tapped. A Kindle with keys keeps the progress window, whose options a
key opens. While another strip is up (a print's, Wi-Fi connecting, GZreader
updating, a diagnostic log being sent) it waits: one strip at a time.
]]

local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local DB = { banner = nil, hidden = false, READY_FOR = 8 }

local function Tasks() return require("gzreader_tasks") end

--- Is the bar used on this device? A touch screen (its key is tapped).
function DB.on()
    local ok, touch = pcall(function() return require("gzreader_touch").on() end)
    return ok and touch == true
end

--- What the bar says for a list of tasks (Tasks.list; pure but for sizes' words): the text, how far (0 to 1, or nil),
--- the task it names (nil: nothing is going), how many more there are.
function DB.words(list, size_text)
    local head, more = nil, 0
    for _i, t in ipairs(list or {}) do
        if t.kind ~= "queued" and not head then head = t else more = more + 1 end
    end
    if not head then return nil, nil, nil, more end
    local frac
    if head.total and head.total > 0 then frac = math.max(0, math.min(1, (head.done or 0) / head.total)) end
    local name = "\u{201C}" .. tostring(head.title or "?") .. "\u{201D}"
    local how
    if head.status then
        how = head.status
    elseif head.kind == "music" or not size_text then
        how = frac and (math.floor(frac * 100) .. "%") or nil
    elseif frac then
        how = T(_("%1% of %2"), math.floor(frac * 100), size_text(head.total))
    elseif (head.done or 0) > 0 then
        how = T(_("%1 so far"), size_text(head.done))
    end
    local text = head.kind == "prepare" and T(_("Preparing %1"), name) or name
    if how then text = text .. " \u{00B7} " .. how end
    if more > 0 then text = text .. " \u{00B7} " .. (more == 1 and _("1 more waiting") or T(_("%1 more waiting"), more)) end
    return text, frac, head, more
end

--- The bar's key for a task (pure): "Stop" when it can be stopped from here, else "Hide".
function DB.key(head)
    if head and head.stop then return _("Stop"), "stop" end
    return _("Hide"), "hide"
end

--- The other strips across the top: a print's, Wi-Fi connecting (gzreader_wifibar.lua), GZreader updating, a
--- diagnostic log being sent to the developer (gzreader_reportbar.lua).
DB.OTHERS = { ["print banner"] = true, ["wifi banner"] = true, ["update banner"] = true, ["report banner"] = true }

--- Is another strip at the top of the screen?
function DB.otherStrip()
    for _i, win in ipairs(UIManager._window_stack or {}) do
        local w = win.widget
        -- (`gz_asks`: a bar that only asks, an update that's there; nothing's going on under it, so this one comes over it)
        -- (and any other strip, whatever it's called: gzreader_noticebar.lua's)
        local other = type(w) == "table" and (DB.OTHERS[w.name] or (w.gz_strip == true and w.name ~= "download banner"))
        if other and not w.closed and not w.gz_asks then return true end
    end
    return false
end

local function close()
    local b = DB.banner
    DB.banner = nil
    if b and not b.closed then UIManager:close(b) end
end

--- Hide the bar until what's going now is done.
function DB.hide()
    DB.hidden = true
    close()
end

--- The choices behind a tap on the bar.
function DB.options()
    local ButtonDialog = require("ui/widget/buttondialog")
    local head = select(3, DB.words(Tasks().list()))
    if not head then return end
    local dialog
    local rows = {}
    local function row(text, fn)
        rows[#rows + 1] = { { text = text, callback = function()
            UIManager:close(dialog)
            fn()
        end } }
    end
    if head.stop then row(_("Stop this download"), function() head.stop(); Tasks().changed() end) end
    row(_("Hide the bar (downloads go on)"), DB.hide)
    row(_("All downloads"), function() pcall(function() Tasks().show() end) end)
    local okd, Download = pcall(require, "gzreader_download")
    if okd and type(Download.queue) == "table" and #Download.queue > 0 then
        row(T(_("Empty the book queue (%1 waiting)"), #Download.queue), function()
            for _i, q in ipairs(Download.queue) do pcall(require("gzreader_recovery").bookDone, q.plugin, q.book.id) end
            Download.queue = {}
            Tasks().changed()
        end)
    end
    row(_("Close"), function() end)
    dialog = ButtonDialog:new{ title = T(_("Downloading %1"), "\u{201C}" .. tostring(head.title or "?") .. "\u{201D}"), title_align = "center", buttons = rows }
    UIManager:show(dialog)
    return dialog
end

--- Bring the bar in line with what's downloading: shown, changed, or put away. Called whenever the tasks change and
--- every few seconds while any are going.
function DB.update()
    if not DB.on() then return end
    local text, frac, head = DB.words(Tasks().list(), function(n) return require("gzreader_progress").size(n) end)
    local b = DB.banner
    if b and b.closed then DB.banner, b = nil, nil end
    if not head then
        DB.hidden = false
        -- (a "Downloaded …" bar stays its few seconds)
        if b and not b.done then close() end
        return
    end
    if DB.hidden then return end
    -- (a "Downloaded …" bar keeps its few seconds, with its Open; the next download's bar after it)
    if b and b.done then return end
    local label, what = DB.key(head)
    if b and (b.gz_key ~= what or b.gz_head ~= (head.book_id or head.title)) then
        -- (another download, or one that's stopped differently: a bar of its own)
        close()
        b = nil
    end
    if not b then
        if DB.otherStrip() then return end -- (a print's banner is up: after it)
        b = require("gzreader_printbanner"):new{
            name = "download banner", text = text, frac = frac, button = label, cancel_text = _("Stopping…"),
            on_cancel = what == "stop" and function() head.stop(); Tasks().changed() end or DB.hide,
            on_tap = DB.options,
        }
        b.gz_key, b.gz_head = what, head.book_id or head.title
        DB.banner = b
        UIManager:show(b)
        return
    end
    if not b.cancelling then b:set(text, frac) end
end

--- A book has arrived: the bar says so for a few seconds, with Open (`open()`). `left`: books still to come. False
--- when the bar isn't used here (the caller shows its own message).
function DB.ready(title, open, left)
    if not DB.on() or DB.hidden then return false end
    if DB.otherStrip() then return false end
    close()
    local said = T(_("Downloaded %1"), "\u{201C}" .. tostring(title or "?") .. "\u{201D}")
    if (left or 0) > 0 then said = said .. " \u{00B7} " .. (left == 1 and _("1 more waiting") or T(_("%1 more waiting"), left)) end
    local b = require("gzreader_printbanner"):new{ name = "download banner", button = open and _("Open") or nil, on_button = open }
    DB.banner = b
    UIManager:show(b)
    b:finish(said, true, DB.READY_FOR)
    return true
end

return DB
