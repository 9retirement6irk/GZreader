-- Downloads' bar across the top of a touch screen (gzreader_downloadbanner.lua): a book coming with two more
-- waiting, further along, its options, then "Downloaded" with Open; music by its tracks. The downloads are
-- stand-ins (the list gzreader_tasks.lua gives is replaced); the bar, its key and what's under it are real.
--   GZ_EMU_MODEL=pw3|kt GZ_EMU_TREE=<tree>/koreader ./run.sh download_bar.lua <out>
-- Checks in <out>/db-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function DB() return require("gzreader_downloadbanner") end
local list = {}
add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local Tasks = require("gzreader_tasks")
    Tasks.list = function() return list end
    E.stopped = 0
    list = {
        { kind = "book", title = "The Left Hand of Darkness", done = 1.2 * 1048576, total = 8.1 * 1048576, book_id = "7", stop = function() E.stopped = E.stopped + 1; list = {} end },
        { kind = "queued", title = "Emma", book_id = "8" }, { kind = "queued", title = "Persuasion", book_id = "9" },
    }
    Tasks.changed()
end, after = 4 })
add({ shot = "db-1-started" })
add({ fn = function(E)
    local b = DB().banner
    local stack = UIM()._window_stack
    local lowered = 0
    for _i, win in ipairs(stack) do if win.gz_print_shift then lowered = lowered + 1 end end
    check(E, b and not b.closed and b.name == "download banner" and b.button == "Stop" and b.text:find("2 more waiting", 1, true) and stack[#stack].widget == b,
        "a book starts: the bar across the top: " .. tostring(b and b.text))
    check(E, lowered == 0, "a page that fills the screen stays where it is: the bar lies over its top row, its foot and bottom toolbars stay (" .. lowered .. " moved)")
    list[1].done = 5.3 * 1048576
    DB().update()
end, after = 3 })
add({ shot = "db-2-further" })
add({ fn = function() require("gzreader_notes").show(require("apps/filemanager/filemanager").instance.gzreader) end, after = 8 })
add({ shot = "db-2b-notes" })
add({ fn = function(E)
    local lowered = 0
    for _i, win in ipairs(UIM()._window_stack) do if win.gz_print_shift then lowered = lowered + 1 end end
    for _i, win in ipairs(UIM()._window_stack) do
        local B = require("gzreader_printbanner")
        E.say("window", tostring(win.widget.name), "y", tostring(win.y), "h", tostring(B.heightOf(win.widget)))
    end
    check(E, lowered == 0, "Notes opened under the bar: not moved either (" .. lowered .. ")")
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.title == "Notes: connect to Memos" then UIM():close(w) end
    end
end, after = 6 })
add({ fn = function(E)
    local b = DB().banner
    check(E, b.frac > 0.6 and b.text:find("65%", 1, true) ~= nil, "it moves along: " .. b.text)
    -- a tap on its words: the choices
    b:handleEvent({ handler = "onGesture", args = { { ges = "tap", pos = { x = 60, y = 10 } } } })
end, after = 3 })
add({ shot = "db-3-options" })
add({ fn = function()
    local fm = require("apps/filemanager/filemanager").instance
    if fm and fm.menu then fm.menu:onShowMenu() end
end, after = 5 })
add({ shot = "db-3b-menu" })
add({ fn = function(E)
    local menu_lowered = false
    for _i, win in ipairs(UIM()._window_stack) do
        local B = require("gzreader_printbanner")
        E.say("window", tostring(win.widget.name), "y", tostring(win.y), "h", tostring(B.heightOf(win.widget)), win.gz_print_shift and "lowered" or "")
        if win.gz_print_shift and (B.heightOf(win.widget) or 0) < 800 then menu_lowered = true end
    end
    check(E, menu_lowered, "KOReader's menu (a drop-down) opened under the bar is drawn lower: its row of tabs stays in reach")
    local fm = require("apps/filemanager/filemanager").instance
    if fm and fm.menu and fm.menu.menu_container then UIM():close(fm.menu.menu_container) end
end, after = 4 })
add({ fn = function(E)
    -- (the bar stays on top; the choices are the window under it)
    local top
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w ~= DB().banner and w.buttons then top = w; break end
    end
    top = top or {}
    local rows = {}
    for _i, r in ipairs(top.buttons or {}) do rows[#rows + 1] = tostring(r[1].text) end
    check(E, rows[1] == "Stop this download" and rows[2]:find("Hide the bar", 1, true) and rows[3] == "All downloads",
        "a tap on the bar: " .. table.concat(rows, " | "))
    UIM():close(top)
    -- the book is here: the next one's turn, and the bar says so with Open
    list = { { kind = "book", title = "Emma", done = 0, total = 3 * 1048576, book_id = "8", stop = function() end }, { kind = "queued", title = "Persuasion", book_id = "9" } }
    E.opened = 0
    DB().ready("The Left Hand of Darkness", function() E.opened = E.opened + 1 end, 2)
end, after = 3 })
add({ shot = "db-4-downloaded" })
add({ fn = function(E)
    local b = DB().banner
    DB().update()
    check(E, b.done and b.button == "Open" and b.text:find("Downloaded", 1, true) and DB().banner == b, "a book that's here: " .. b.text .. " [Open]; the next download's bar waits")
    -- Open
    local x, y, w, h = b:cancelBox()
    b:handleEvent({ handler = "onGesture", args = { { ges = "tap", pos = { x = x + math.floor(w / 2), y = y + math.floor(h / 2) } } } })
    check(E, E.opened == 1 and b.closed, "Open opens it, and the bar goes")
    DB().update()
end, after = 3 })
add({ shot = "db-5-next" })
add({ fn = function(E)
    local b = DB().banner
    check(E, b and not b.done and b.text:find("Emma", 1, true) and b.text:find("1 more waiting", 1, true), "the next book's bar: " .. tostring(b and b.text))
    -- Stop
    local stopped = 0
    list[1].stop = function() stopped = stopped + 1; list = {} end
    local x, y, w, h = b:cancelBox()
    DB().banner.on_cancel = function() list[1].stop(); require("gzreader_tasks").changed() end
    b:handleEvent({ handler = "onGesture", args = { { ges = "tap", pos = { x = x + math.floor(w / 2), y = y + math.floor(h / 2) } } } })
    E.stops = stopped
end, after = 4 })
add({ fn = function(E)
    local lowered = 0
    for _i, win in ipairs(UIM()._window_stack) do if win.gz_print_shift then lowered = lowered + 1 end end
    check(E, E.stops == 1 and DB().banner == nil and lowered == 0, "Stop stops it; nothing left to download: the bar goes and the page is back where it was")
    list = { { kind = "music", title = "Kind of Blue", done = 41, total = 100, status = "track 3 of 12 \u{00B7} 41%", stop = function() end } }
    require("gzreader_tasks").changed()
end, after = 4 })
add({ shot = "db-6-music" })
add({ fn = function(E)
    local b = DB().banner
    check(E, b and b.text:find("track 3 of 12", 1, true) and b.button == "Stop", "music: " .. tostring(b and b.text))
    list = {}
    DB().update()
    local f = io.open(E.out .. "/db-checks.txt", "w"); f:write(table.concat(checks, "\n") .. "\n"); f:close()
end, after = 2 })
return s
