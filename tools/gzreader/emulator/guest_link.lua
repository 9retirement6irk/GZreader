-- Someone without a Kindle (gzreader_gamefriends.lua): New game with friends with their row, and their link as a
-- QR code (gzreader_pairscreen.lua). No hub is asked: the people are set here, and the link is an example.com one.
--   GZ_EMU_MODEL=scribe|pw3|kt GZ_EMU_TREE=<tree>/koreader ./run.sh guest_link.lua <out>
-- Checks in <out>/gl-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function top() return UIM()._window_stack[#UIM()._window_stack].widget end
local LINK = "https://hub.example.com/play/guest#Q2xhdWRlIGRyZXcgdGhpcyBleGFtcGxl"

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local HG = require("gzreader_hubgames")
    HG.available = function() return true end
    HG.guest = function() return nil end
    HG.request = function(_p, method, path, _body, cb)
        if method == "GET" and path == "/api/v1/people" then
            return cb(200, { me = 1, people = { { id = 1, name = "Will" }, { id = 2, name = "Maya" }, { id = 3, name = "Sam" } } })
        end
        cb(nil, "offline")
    end
    E.friends = require("gzreader_gamefriends")
    E.friends.newGame(plugin(), "wordtiles", { [2] = true }, function() end)
end, after = 4 })
add({ shot = "gl-1-friends" })
add({ fn = function(E)
    local t = top()
    local texts = {}
    for _i, r in ipairs(t.buttons or {}) do for _j, b in ipairs(r) do texts[#texts + 1] = b.text end end
    local joined = table.concat(texts, "|")
    check(E, joined:find("Someone without a Kindle\u{2026}", 1, true) ~= nil and joined:find("Invite Maya", 1, true) ~= nil,
        "New game with friends: Someone without a Kindle… under the people (" .. joined .. ")")
    UIM():close(t)
    E.qr = E.friends.showLinks(plugin(), "wordtiles", { { name = "Grandma", link = LINK } })
end, after = 4 })
add({ shot = "gl-2-qr" })
add({ fn = function(E)
    local t = top()
    check(E, t.name == "QR code screen" and t.url == LINK and t.title == "Grandma can play on a phone", "her link as a QR code: " .. tostring(t.title))
    local f = io.open(E.out .. "/gl-checks.txt", "w"); f:write(table.concat(checks, "\n") .. "\n"); f:close()
end, after = 1 })
return s
