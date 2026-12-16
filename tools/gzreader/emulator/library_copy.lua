-- The library copy on the Kindle (gzreader_libcopy.lua) against the test suite's mock Grimmory on
-- 127.0.0.1:18080 (`python3 ../tests/mock_grimmory.py 18080`): signed in, the index built (it
-- writes the copy), then Wi-Fi taken as off: all books, a search and a book's page answered from
-- the copy, nothing asked of the server. Shots: <out>/copy-all.png, copy-search.png,
-- copy-page.png; checks in <out>/library_copy.txt.
--   GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader EMU_TIMEOUT=400 run.sh library_copy.lua <out>
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local requests = 0

add({ fn = function()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    lines[#lines + 1] = "info sign-in: " .. tostring(plugin().api:login("http://127.0.0.1:18080", "will", "hunter22"))
end, after = 3 })
add({ fn = function()
    require("gzreader_index").build(plugin(), false, function(built, err)
        lines[#lines + 1] = "info index: " .. tostring(built and built.total or err)
    end)
end, after = 25 })
add({ fn = function()
    local Copy = require("gzreader_libcopy")
    local info = Copy.info() or {}
    check(Copy.reader(plugin()) ~= nil and (tonumber(info.count) or 0) > 0, "the index wrote the copy: " .. tostring(info.count) .. " books")
    -- Wi-Fi off from here; any request to the server is counted
    require("gzreader_net").connected = function() return false end
    local api = plugin().api
    local orig = api.call
    api.call = function(...) requests = requests + 1; return orig(...) end
    local B = require("gzreader_browser")
    local b = B:new(plugin())
    b:show()
    b:openPaged("All books", { sort = "title", dir = "asc" })
    _G.gz_copy_browser = b
end, after = 4 })
add({ fn = function()
    local b = _G.gz_copy_browser
    local n = b.menu and #b.menu.item_table or 0
    check(n > 5 and requests == 0, "Wi-Fi off: all books from the copy (" .. n .. " rows), nothing asked of the server")
end, after = 1 })
add({ shot = "copy-all" })
add({ fn = function() _G.gz_copy_browser:search("saga", "books") end, after = 4 })
add({ fn = function()
    local b = _G.gz_copy_browser
    local t = {}
    for _i, it in ipairs(b.menu and b.menu.item_table or {}) do if it.book then t[#t + 1] = tostring(it.book.id) end end
    check(#t > 0 and requests == 0, "Wi-Fi off: a search from the copy: " .. table.concat(t, ","))
end, after = 1 })
add({ shot = "copy-search" })
add({ fn = function()
    require("gzreader_bookpage").show(_G.gz_copy_browser, { id = 5, title = "Book 05" })
end, after = 6 })
add({ fn = function()
    local w = top()
    check(w and w.book and tostring(w.book.id) == "5" and requests == 0, "Wi-Fi off: a book's page from the copy, its series below")
end, after = 1 })
add({ shot = "copy-page" })
add({ fn = function(E)
    lines[#lines + 1] = "info requests to the server with Wi-Fi off: " .. requests
    local f = io.open(E.out .. "/library_copy.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
