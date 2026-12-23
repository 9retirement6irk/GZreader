-- People without a Kindle (gzreader_gamefriends.lua): New game with friends with seats for them, the code screen
-- (gzreader_pairscreen.lua: the short address, the code, a QR code of both), and Your games' cards for a game with
-- a code (Show code) and an invite to a guest (QR code). No hub is asked: what it would answer is set here, with
-- example.com addresses.
--   GZ_EMU_MODEL=scribe|pw3|kt GZ_EMU_TREE=<tree>/koreader ./run.sh guest_code.lua <out>
-- Checks in <out>/gc-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function top() return UIM()._window_stack[#UIM()._window_stack].widget end
local function rows(t)
    local texts = {}
    for _i, r in ipairs(t.buttons or {}) do for _j, b in ipairs(r) do texts[#texts + 1] = b.text end end
    return texts
end
local function press(t, text)
    for _i, r in ipairs(t.buttons or {}) do for _j, b in ipairs(r) do if b.text == text then return b.callback() end end end
end
local CODE = { code = "482915", path = "/join#482915", address = "https://hub.example.com/join", url = "https://hub.example.com/join#482915", left = 2 }

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local HG = require("gzreader_hubgames")
    HG.available = function() return true end
    HG.guest = function() return nil end
    local now = os.time()
    HG.request = function(_p, method, path, _body, cb)
        if method == "GET" and path == "/api/v1/people" then
            return cb(200, { me = 1, people = { { id = 1, name = "Will" }, { id = 2, name = "Maya" }, { id = 3, name = "Sam" },
                { id = 4, name = "Grandma (Will's guest)", guest_of = 1 } } })
        end
        if method == "GET" and path == "/api/v1/games" then
            return cb(200, { me = 1, games = {
                { id = 11, kind = "wordtiles", by = 1, players = { 1 }, invited = {}, seats = 3, state = "waiting", updated = now - 30, code = true },
                { id = 12, kind = "mancala", by = 1, players = { 1 }, invited = { 4 }, seats = 2, state = "waiting", updated = now - 90 },
            } })
        end
        cb(nil, "offline")
    end
    E.friends = require("gzreader_gamefriends")
    E.friends.newGame(plugin(), "wordtiles", { [2] = true }, function() end)
    local t = top()
    press(t, "People without a Kindle: none")
    press(top(), "People without a Kindle: 1")
end, after = 4 })
add({ shot = "gc-1-friends" })
add({ fn = function(E)
    local t = top()
    local joined = table.concat(rows(t), "|")
    check(E, joined:find("People without a Kindle: 2", 1, true) ~= nil and joined:find("Invite Maya and 2 people without a Kindle", 1, true) ~= nil,
        "New game with friends: two seats for people without a Kindle, and Invite says so (" .. joined .. ")")
    UIM():close(t)
    E.friends.showCode(plugin(), "wordtiles", CODE)
end, after = 4 })
add({ shot = "gc-2-code" })
add({ fn = function(E)
    local t = top()
    check(E, t.name == "QR code screen" and t.url == CODE.url and t.address == "hub.example.com/join" and t.pin == "482915"
        and t.pin_widget and t.pin_widget.text == "Code 482 915" and t.title == "Word Tiles with people without a Kindle",
        "the code screen: the short address, the code, a QR code of both (" .. tostring(t.pin_widget and t.pin_widget.text) .. ")")
    UIM():close(t)
    require("gzreader_gamefriendsscreen").show(plugin(), "friends", nil, function() end)
end, after = 5 })
add({ shot = "gc-3-sent" })
add({ fn = function(E)
    local t = top()
    local seen = {}
    for _i, d in ipairs(t.draw or {}) do
        if d.kind == "sent" then
            local keys = {}
            for _j, b in ipairs(d.keys or {}) do keys[#keys + 1] = b.id end
            seen[#seen + 1] = table.concat(keys, "+")
        end
    end
    local got = table.concat(seen, " / ")
    check(E, got == "code / cancel+qr", "Your games: a game with a code has Show code; an invite to a guest, Cancel invite and QR code (" .. got .. ")")
    local f = io.open(E.out .. "/gc-checks.txt", "w"); f:write(table.concat(checks, "\n") .. "\n"); f:close()
end, after = 1 })
return s
