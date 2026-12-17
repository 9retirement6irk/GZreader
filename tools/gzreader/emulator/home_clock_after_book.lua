-- Home's clock after a book (GZ_EMU_BOOK = an EPUB): the widget board, a book opened and left,
-- then two minutes at Home. The log's "home +130" line must show home_minute at the time the
-- line was written (it stood still at the minute the book was opened, before the fix).
--   GZ_EMU_BOOK=<epub> GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader EMU_TIMEOUT=260 ./run.sh home_clock_after_book.lua <out>
local s = { start = 12 }
local function add(t) s[#s + 1] = t end
add({ fn = function()
    local UIManager = require("ui/uimanager")
    for _i, w in ipairs(UIManager._window_stack or {}) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIManager:close(w.widget) end
    end
end, after = 4 })
local function say(E, tag)
    local UIManager = require("ui/uimanager")
    local top = UIManager._window_stack[#UIManager._window_stack].widget
    E.say(tag .. " at " .. os.date("%H:%M:%S") .. " top=" .. tostring(top.name) .. " home_minute=" .. tostring(top._zen_home_clock_minute)
        .. " parked=" .. tostring(top._zen_home_parked) .. " gz_tick=" .. tostring(top._gz_status_clock_tick ~= nil))
end
add({ fn = function(E) require("gzreader_homemenu").chooseDisplay("board"); rawget(_G, "__ZEN_UI_NAVBAR_OPEN_TAB")("home") end, after = 14 })
add({ fn = function(E) say(E, "board") end, after = 1 })
add({ fn = function(E) require("apps/reader/readerui"):showReader(os.getenv("GZ_EMU_BOOK")) end, after = 20 })
add({ fn = function(E) E.say("in book: " .. tostring(require("apps/reader/readerui").instance ~= nil)); require("apps/reader/readerui").instance:onHome() end, after = 15 })
add({ fn = function(E) say(E, "after the book"); rawget(_G, "__ZEN_UI_NAVBAR_OPEN_TAB")("home") end, after = 8 })
add({ fn = function(E) say(E, "home again") end, after = 130 })
add({ fn = function(E) say(E, "home +130") end, after = 1 })
add({ shot = "clock-after-book-2" })
return s
