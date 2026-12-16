-- The quick panel's View: Widget board is Home as a board and the Library together; Bookshelf (a list,
-- Tiles) is Home, Downloads and the Catalog that way. Chosen from Downloads and from the Library.
--   GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader ./run.sh view_board_library.lua <out>
-- Checks in <out>/view-checks.txt.
local s = { start = 12 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function HB() return require("gzreader_homeboard") end
local function Lib() return require("gzreader_library") end
local function HM() return require("gzreader_homemenu") end
local function open(id) rawget(_G, "__ZEN_UI_NAVBAR_OPEN_TAB")(id) end
add({ fn = function()
    local UIManager = require("ui/uimanager")
    for _i, w in ipairs(UIManager._window_stack or {}) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIManager:close(w.widget) end
    end
end, after = 4 })
add({ fn = function() HM().chooseDisplay("bookshelf"); open("books") end, after = 12 })
add({ shot = "view-1-bookshelf-downloads" })
add({ fn = function(E)
    check(E, not HB().enabled() and not Lib().enabled() and Lib().tabShowing() == "downloads", "Bookshelf: Downloads is its own tab (" .. tostring(Lib().tabShowing()) .. ")")
    HM().showDisplay()
end, after = 6 })
add({ shot = "view-2-choices" })
add({ fn = function(E)
    local UIManager = require("ui/uimanager")
    local top = UIManager._window_stack[#UIManager._window_stack].widget
    local labels = {}
    for _i, row in ipairs(top.buttons or {}) do labels[#labels + 1] = (row[1].text:gsub("[^%w ]", ""):gsub("^%s+", ""):gsub("%s+$", "")) end
    check(E, #labels == 5 and not table.concat(labels, "|"):find("Unified", 1, true), "View's choices: " .. table.concat(labels, " | "))
    UIManager:close(top)
    HM().chooseDisplay("board")
end, after = 14 })
add({ shot = "view-3-board-chosen-on-downloads" })
add({ fn = function(E)
    check(E, HB().enabled() and Lib().enabled() and Lib().tabShowing() == "library", "Widget board chosen on Downloads: the Library is showing (" .. tostring(Lib().tabShowing()) .. ")")
    open("home")
end, after = 12 })
add({ shot = "view-4-board-home" })
add({ fn = function(E)
    check(E, HB().atHome(), "Home is the widget board")
    open("ct_grimmory")
end, after = 12 })
add({ fn = function(E)
    check(E, Lib().tabShowing() == "library", "the Library tab again")
    HM().chooseDisplay("bookshelf")
end, after = 14 })
add({ shot = "view-5-bookshelf-chosen-on-library" })
add({ fn = function(E)
    check(E, not HB().enabled() and not Lib().enabled() and Lib().tabShowing() == "library", "Bookshelf chosen on the Library: the Catalog's tab, Downloads its own again")
    open("home")
end, after = 12 })
add({ shot = "view-6-bookshelf-home" })
add({ fn = function(E)
    local f = io.open(E.out .. "/view-checks.txt", "w")
    f:write(table.concat(checks, "\n"), "\n"); f:close()
end, after = 2 })
return s
