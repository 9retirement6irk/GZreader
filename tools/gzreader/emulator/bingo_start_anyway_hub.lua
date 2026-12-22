-- Bingo's Start anyway on the device hub (gzreader_bingoroom.lua's mayStart and
-- startAnyway, the hall in gzreader_bingoscreen.lua): this Kindle joins a real
-- hub as Will and starts a room; Maya joins from outside (her own device token,
-- through the hub's API) and doesn't press Ready. Will presses Ready: his
-- button says Start anyway. He presses it: asked first, naming who it won't
-- wait for. Wait leaves everything as it was; Start calling has the hub call
-- the first ball for both, and Maya's device hears who started it.
--   bingo_hub.sh <tree>/koreader <out> [model] bingo_start_anyway_hub
-- Checks in <out>/bingo-start-anyway-hub-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg)
    checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg
    E.say(checks[#checks])
end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local HUB, CODE_ME, CODE_MAYA = os.getenv("GZ_HUB"), os.getenv("GZ_HUB_CODE_ME"), os.getenv("GZ_HUB_CODE_MAYA")
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function hall() return require("gzreader_bingoscreen").instance end
-- Maya, from outside: her device's token and the hub's API
local function maya(method, path, body) return require("gzreader_hubgames").raw(HUB, _G.GZ_MAYA_TOKEN, method, path, body) end
local function button(E) return select(2, require("gzreader_bingoroom").callButton(E.room)) end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local p = plugin()
    require("gzreader_gameboard").applySetup(p, { gz_paper = true, gz_games = true })
    require("gzreader_daily").fetch = function() return nil, "offline" end
    local ok, err = require("gzreader_hub").connect(p, HUB, CODE_ME)
    local code, data = require("gzreader_hubgames").raw(HUB, "none", "POST", "/api/v1/enrol", { code = CODE_MAYA, name = "Maya's Kindle" })
    _G.GZ_MAYA_TOKEN = type(data) == "table" and data.token
    check(E, ok == true and code == 201 and _G.GZ_MAYA_TOKEN ~= nil, "this Kindle joins the hub as Will; Maya's device joins too " .. tostring(err))
    -- (Start a room, as "Open game" → "Start a game" does)
    require("gzreader_bingoroom").start(p, function(room)
        require("gzreader_bingoscreen").show(p, { room = room, on_close = function() end })
    end)
end, after = 8 })
add({ fn = function(E)
    local h = hall()
    E.room = h and h.room
    check(E, E.room ~= nil and #E.room.players == 1 and button(E) == "Ready", "a room of Will's own: his button says Ready")
    maya("POST", "/api/v1/games/" .. E.room.id .. "/join", { join = true })
end, after = 8 })
add({ fn = function(E)
    local Room = require("gzreader_bingoroom")
    check(E, #E.room.players == 2 and not Room.mayStart(E.room) and button(E) == "Ready",
        "Maya's in the room and hasn't pressed Ready: Will, not ready himself yet, still has Ready (" .. tostring(button(E)) .. ")")
    hall():call() -- (Will's Ready)
end, after = 8 })
add({ shot = "bingo-start-1-start-anyway" })
add({ fn = function(E)
    local Room = require("gzreader_bingoroom")
    check(E, #E.room.calls == 0 and Room.mayStart(E.room) and button(E) == "Start anyway" and Room.notYet(E.room) == "Maya",
        "Will's ready and Maya isn't: nothing called, and his button says Start anyway (" .. tostring(button(E)) .. ")")
    check(E, Room.lines(E.room).hint == "Or press Start anyway: a ball every 8 seconds." and Room.lines(E.room).earlier == "Ready: you · Not yet: Maya",
        "the hall says who's ready and who isn't, and that he can start it himself (" .. tostring(Room.lines(E.room).earlier) .. ")")
    hall():call() -- (Start anyway: asks first)
end, after = 3 })
add({ shot = "bingo-start-2-ask" })
add({ fn = function(E)
    local box = top()
    E.box = box
    check(E, box and tostring(box.text):find("Start calling now, without waiting for Maya?", 1, true) ~= nil and box.ok_text == "Start calling" and box.cancel_text == "Wait"
        and #E.room.calls == 0, "Start anyway asks first, naming who it won't wait for; nothing's called yet")
    -- (Wait: as it was)
    if box and box.cancel_callback then box.cancel_callback() end
    if box then UIM():close(box) end
end, after = 3 })
add({ fn = function(E)
    local got = select(2, maya("GET", "/api/v1/games/" .. E.room.id .. "/events?after=0"))
    local kinds = {}
    for _i, e in ipairs(type(got) == "table" and got.events or {}) do kinds[#kinds + 1] = e.kind end
    check(E, #E.room.calls == 0 and button(E) == "Start anyway" and not table.concat(kinds, ","):find("start", 1, true),
        "Wait: no ball, nothing told to the hub, and the button still says Start anyway (" .. table.concat(kinds, ",") .. ")")
    hall():call()
end, after = 3 })
add({ fn = function(E)
    local box = top()
    check(E, box and box.ok_callback ~= nil and box ~= E.box, "asked again")
    if box then
        UIM():close(box)
        box.ok_callback() -- (Start calling)
    end
end, after = 8 })
add({ shot = "bingo-start-3-calling" })
add({ fn = function(E)
    local Room = require("gzreader_bingoroom")
    local got = select(2, maya("GET", "/api/v1/games/" .. E.room.id .. "/events?after=0"))
    local start, draws = nil, 0
    for _i, e in ipairs(type(got) == "table" and got.events or {}) do
        if e.kind == "start" then start = e end
        if e.kind == "draw" then draws = draws + 1 end
    end
    check(E, #E.room.calls >= 1 and not Room.mayStart(E.room) and tostring(button(E)):find("A ball every", 1, true) ~= nil,
        "Start calling: the hub calls the first ball, the hall shows it, and the button says how often a ball comes (" .. tostring(button(E)) .. ")")
    check(E, start and tonumber(start.by) == E.room.me and draws >= 1, "Maya's device hears it from the hub: who started the calling, and the ball")
    require("gzreader_log").flush()
    local f = io.open(E.out .. "/bingo-start-anyway-hub-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
