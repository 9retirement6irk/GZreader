--[[--
Downloads screen and download status in the Home title bar.

Everything GZreader is fetching or preparing in one place: the book being
downloaded and the ones waiting in the queue, audiobook downloads and the
audiobook "preparing" step, and music downloads (track n of m; stoppable). From the GZreader menu (Menu key on Home),
the Home or Reading menu → Downloads (while something downloads): reopen a progress
bar, stop the current download, take a book out of the queue, empty the
queue.

The status bar (ZenOS's title bar on Home and in the library) shows a
download icon with the current percentage and how many are waiting,
updated every 3 seconds while something downloads (only the item itself is
refreshed on the screen), and nothing otherwise.
]]

local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local _ = require("gettext")
local T = require("ffi/util").template

local Tasks = { REFRESH = 3 } -- s between status bar updates while something downloads (was 10)

local ICON = "\xEF\x80\x99" -- Nerd Fonts / Font Awesome "download"

local function Download() return package.loaded["gzreader_download"] end
local function Audiobook() return package.loaded["gzreader_audiobook"] end

local function pct(done, total)
    if total and total > 0 then return math.floor(math.min(done or 0, total) * 100 / total) end
end

--- Current work: { kind, title, done, total, open, stop, book_id }.
function Tasks.list()
    local out = {}
    local D = Download()
    if D and D.active then
        local j = D.active
        out[#out + 1] = { kind = "book", title = j.title, done = j.last_size or 0, total = j.expected,
            open = j.open_dialog, stop = j.stop and function() j.stop("cancelled") end, book_id = j.book_id }
    end
    local A = Audiobook()
    if A and A.active_download then
        local s = A.active_download
        out[#out + 1] = { kind = "audiobook", title = s.title, done = s.done, total = s.total, open = s.open_dialog }
    end
    if A and A.active_prepare then
        local s = A.active_prepare
        out[#out + 1] = { kind = "prepare", title = s.title, done = s.done, total = s.total, open = s.open_dialog }
    end
    local M = package.loaded["gzreader_music"]
    if M then
        for dir, st in pairs(M.downloads) do
            out[#out + 1] = { kind = "music", title = st.title, done = math.floor(M.fraction(st) * 100), total = 100,
                status = M.progressShort(st), stop = function() M.stop(dir) end }
        end
    end
    if D then
        for _i, q in ipairs(D.queue) do
            out[#out + 1] = { kind = "queued", title = q.book.title, book_id = q.book.id }
        end
    end
    return out
end

function Tasks.count() return #Tasks.list() end

--- Status bar item: icon, label.
function Tasks.status()
    local list = Tasks.list()
    if #list == 0 then return nil end
    local first, waiting = nil, 0
    for _i, t in ipairs(list) do
        if t.kind == "queued" then waiting = waiting + 1 elseif not first then first = t end
    end
    local label = ""
    if first then
        local p = pct(first.done, first.total)
        label = p and (p .. "%") or (first.kind == "prepare" and _("preparing") or _("downloading"))
    end
    if waiting > 0 then label = label .. (label ~= "" and " " or "") .. "+" .. waiting end
    return ICON, " " .. label
end

local ticking
local function tick()
    ticking = nil
    UIManager:broadcastEvent(Event:new("GzDownloadsChanged"))
    -- (the bar across the top of a touch screen: gzreader_downloadbanner.lua)
    pcall(function() require("gzreader_downloadbanner").update() end)
    if Tasks.count() > 0 then
        ticking = tick
        UIManager:scheduleIn(Tasks.REFRESH, tick)
    end
end

--- Something started, finished or changed: refresh the status bar now and
--- keep refreshing while anything is going on.
function Tasks.changed()
    if ticking then UIManager:unschedule(ticking); ticking = nil end
    UIManager:nextTick(tick)
end

function Tasks.installStatusBar()
    local register = rawget(_G, "__ZEN_UI_REGISTER_STATUS_ITEM")
    if type(register) == "function" then
        register("gz_downloads", Tasks.status, { label = _("GZreader downloads"), side = "left" })
    end
end

--- A line of the Downloads screen: the title, what it's at on the right,
--- and an icon for what's happening (downloading, preparing, waiting).
--- (short enough for the right of a row: "39% of 76.8 MB")
function Tasks.line(t)
    local Progress = require("gzreader_progress")
    local Rows = require("gzreader_rows")
    local name = t.title or "?"
    if t.kind == "queued" then return name, _("waiting"), "tbr" end
    local status = t.status
    if not status then
        local p = pct(t.done, t.total)
        status = p and T(_("%1% of %2"), p, Progress.size(t.total)) or T(_("%1 so far"), Progress.size(t.done or 0))
    end
    if t.kind == "prepare" then return name, status, "refresh" end
    return name, status, (t.kind == "music" and Rows.FILE.music) or (t.kind == "audiobook" and Rows.FILE.readaloud) or "download"
end

--- Which lines of the page shown changed between two lists: their numbers
--- on the page, and whether anything changed at all. nil when the list
--- itself changed (a download done, one queued): then all of it is redrawn.
function Tasks.changedRows(old, new, page, perpage)
    if #old ~= #new then return nil, true end
    perpage = perpage or #new
    local first = ((page or 1) - 1) * perpage
    local rows, any = {}, false
    for i = 1, #new do
        local a, b = new[i], old[i]
        if a.text ~= b.text or a.mandatory ~= b.mandatory then
            any = true
            if i > first and i <= first + perpage then rows[#rows + 1] = i - first end
        end
    end
    return rows, any
end

--- Show `new` in the Downloads screen `menu`, on the same page, refreshing
--- on the e-ink only the lines that changed (a full list redraw when the
--- list itself changed).
function Tasks.update(menu, new)
    local rows, any = Tasks.changedRows(menu.item_table or {}, new, menu.page, menu.perpage)
    if not any then return "same" end
    if rows and #rows == 0 then
        menu.item_table = new -- (only on another page: drawn when it's shown)
        return "offpage"
    end
    if not rows then
        menu:switchItemTable(nil, new, -1)
        return "all"
    end
    -- the menu repaints itself as usual; the screen refresh is cut to the lines
    local orig = UIManager.setDirty
    UIManager.setDirty = function(um, widget, how, ...)
        if (widget == menu or widget == menu.show_parent) and type(how) == "function" then
            return orig(um, widget, function()
                local rect
                for _i, r in ipairs(rows) do
                    local it = menu.item_group and menu.item_group[r]
                    local d = it and it.dimen
                    if d and d.w and d.w > 0 then rect = rect and rect:combine(d) or d:copy() end
                end
                if rect then return "ui", rect end
                return how()
            end)
        end
        return orig(um, widget, how, ...)
    end
    local ok, err = pcall(menu.switchItemTable, menu, nil, new, -1)
    UIManager.setDirty = orig
    if not ok then error(err, 0) end
    return "rows", rows
end

--- The Downloads screen.
function Tasks.show()
    local Menu = require("ui/widget/menu")
    local ButtonDialog = require("ui/widget/buttondialog")
    local InfoMessage = require("ui/widget/infomessage")
    local menu
    local function items()
        local list, out = Tasks.list(), {}
        for _i, t in ipairs(list) do
            local text, status, icon = Tasks.line(t)
            out[#out + 1] = {
                text = text, mandatory = status, gz_icon = icon,
                callback = function()
                    local buttons = {}
                    if t.open then
                        buttons[#buttons + 1] = {{ text = _("Show progress"), callback = function()
                            UIManager:close(menu._gz_options); UIManager:close(menu); t.open()
                        end }}
                    end
                    if t.stop then
                        buttons[#buttons + 1] = {{ text = _("Stop this download"), callback = function()
                            UIManager:close(menu._gz_options); t.stop(); menu:switchItemTable(nil, items())
                        end }}
                    end
                    if t.kind == "queued" then
                        buttons[#buttons + 1] = {{ text = _("Take it out of the queue"), callback = function()
                            UIManager:close(menu._gz_options); Download().unqueue(t.book_id); menu:switchItemTable(nil, items())
                        end }}
                    end
                    buttons[#buttons + 1] = {{ text = _("Close"), callback = function() UIManager:close(menu._gz_options) end }}
                    menu._gz_options = ButtonDialog:new{ title = t.title or "", buttons = buttons }
                    UIManager:show(menu._gz_options)
                end,
            }
        end
        local D = Download()
        if D and #D.queue > 1 then
            out[#out + 1] = { text = _("Empty the queue"), mandatory = T(_("%1 waiting"), #D.queue), gz_icon = "delete", callback = function()
                D.queue = {}
                Tasks.changed()
                menu:switchItemTable(nil, items())
            end }
        end
        if #out == 0 then out[1] = { text = _("Nothing is downloading."), gz_icon = "download", select_enabled = false } end
        return require("gzreader_rows").mark(out)
    end
    menu = Menu:new{
        title = _("Downloads"), item_table = items(),
        is_borderless = true, is_popout = false, covers_fullscreen = true, title_bar_fm_style = true,
    }
    require("gzreader_rows").apply(menu)
    -- keep the percentages current while it's open: only lines that changed,
    -- on the page shown (was: the whole screen redrawn every 5 s, back to page 1)
    local function refresh()
        if not menu._gz_open then return end
        Tasks.update(menu, items())
        UIManager:scheduleIn(5, refresh)
    end
    menu._gz_open = true
    local orig = menu.onCloseWidget
    menu.onCloseWidget = function(m, ...)
        m._gz_open = false
        UIManager:unschedule(refresh)
        if orig then return orig(m, ...) end
    end
    UIManager:show(menu, "full")
    UIManager:scheduleIn(5, refresh)
    if Tasks.count() == 0 then
        UIManager:show(InfoMessage:new{ text = _("Nothing is downloading."), timeout = 2 })
    end
end

--- Menu entry (shown only while something is going on).
function Tasks.menuItem()
    return {
        text_func = function()
            local n = Tasks.count()
            return n > 0 and T(_("Downloads (%1)"), n) or _("Downloads")
        end,
        callback = function(touchmenu)
            if touchmenu and touchmenu.closeMenu then touchmenu:closeMenu() end
            Tasks.show()
        end,
    }
end

return Tasks
