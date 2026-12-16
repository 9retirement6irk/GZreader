-- Printing from the drawing screen (gzreader_drawscreen.lua → gzreader_print.lua)
-- with the real KOReader: two pages drawn on, Options → Print all pages.
-- Needs tools/gzreader/emulator/demo/mock_printer.py on GZ_EMU_PRINTER (default
-- 127.0.0.1:18631); what the printer got: GET /__jobs. Writes <out>/print_drawing_tour.txt.
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function screen()
    for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == "gz_drawscreen" then return w.widget end end
end
local PRINTER = os.getenv("GZ_EMU_PRINTER") or "127.0.0.1:18631"
local results = {}
local W, H
local function printing(name, fn)
    local Print = require("gzreader_print")
    local start = Print.start
    Print.start = function(pl, spec) spec.on_done = function(res) results[name] = res end; return start(pl, spec) end
    local ok, err = pcall(fn, Print)
    Print.start = start
    if not ok then results[name] = { ok = false, err = "tour: " .. tostring(err) } end
end
local function rowIds(d)
    local ids = {}
    for _i, r in ipairs(d:flyoutRows("options")) do ids[#ids + 1] = r.id end
    return "," .. table.concat(ids, ",") .. ","
end

add({ fn = function()
    W, H = require("device").screen:getWidth(), require("device").screen:getHeight()
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    local Print = require("gzreader_print")
    Print.store(plugin()).address, Print.store(plugin()).name = PRINTER, "Mock Printer"
    G_reader_settings:saveSetting("gzreader_drawing_paper", "ruled-medium")
    require("gzreader_drawscreen").show{ plugin = plugin(), on_done = function() end, on_cancel = function() end }
end, after = 5 })
add({ fn = function(E) E.finger({ { W * 0.2, H * 0.3 }, { W * 0.5, H * 0.35 }, { W * 0.8, H * 0.3 } }, 0.25) end, after = 1 })
add({ fn = function(E) E.finger({ { W * 0.3, H * 0.5 }, { W * 0.3, H * 0.7 }, { W * 0.7, H * 0.7 } }, 0.25) end, after = 1 })
add({ fn = function()
    local d = screen()
    check(d and #d.sketch:live() == 2, "two strokes on a ruled page")
    check(d:canPrint() and rowIds(d):find(",print-page,", 1, true) ~= nil and not rowIds(d):find(",print-all,", 1, true), "Options has Print (one page: no Print all pages)")
    d:newPage()
end, after = 2 })
add({ fn = function(E) E.finger({ { W * 0.2, H * 0.6 }, { W * 0.8, H * 0.4 } }, 0.25) end, after = 1.5 })
add({ fn = function()
    local d = screen()
    check(#d.pages == 2 and d.index == 2 and rowIds(d):find(",print-page,print-all,", 1, true) ~= nil, "a second page: Print this page, Print all pages")
    d:setFlyout("options")
end, after = 1 })
add({ shot = "print-drawing-1-options" })
add({ fn = function()
    local d = screen()
    d:setFlyout(nil)
    printing("all", function() d:printPages(true) end)
end, after = 2 })
add({ wait_for = function() return results.all ~= nil end, timeout = 120 })
add({ fn = function()
    local d = screen()
    local r = results.all or {}
    check(r.ok == true and r.pages == 2 and r.jobs == 1, "Print all pages: two pages in one job (" .. tostring(r.err or r.state) .. ")")
    check(d and d.index == 2 and #d.pages == 2 and #d.sketch:live() == 1 and not d._saving, "the drawing screen is still on its page, as it was (the pages were turned in the background)")
    printing("one", function() d:printPages(false) end)
end, after = 2 })
add({ wait_for = function() return results.one ~= nil end, timeout = 120 })
add({ fn = function(E)
    local r = results.one or {}
    check(r.ok == true and r.pages == 1, "Print this page: one page (" .. tostring(r.err or r.state) .. ")")
    local f = io.open(E.out .. "/print_drawing_tour.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
    for _i, l in ipairs(lines) do print("[emu] " .. l) end
end, after = 1 })
return s
