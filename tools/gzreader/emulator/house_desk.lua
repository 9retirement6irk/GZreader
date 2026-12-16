-- The House tab's control desk (gzreader_houseview.lua) with demo/mock_homeassistant.py on 127.0.0.1:18095:
-- the board with its physical controls, the featured room following the room sensor (Edit → Featured room →
-- Follow me; the mock's sensor.phone_room), a room's page, and Scents with its two tabs (Personal, Home).
--   python3 -I demo/mock_homeassistant.py 18095 &      (a fresh one each run: it keeps its state)
--   GZ_EMU_MODEL=scribe|pw3 GZ_EMU_TREE=<tree>/koreader ./run.sh house_desk.lua <out>
-- Checks in <out>/desk-checks.txt.
local s = { start = 12 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function House() return require("gzreader_house") end
local function wall() local t = House().instance; return t and t.menu and t.menu._gz_wall end
local function card(kind)
    for _i, c in ipairs(wall() and wall().cards or {}) do if c.kind == kind then return c end end
end
local function set(id, state)
    os.execute("curl -s -X POST 'http://127.0.0.1:18095/__set?id=" .. id .. "&state=" .. state .. "' > /dev/null")
end
add({ fn = function()
    local UIManager = require("ui/uimanager")
    for _i, w in ipairs(UIManager._window_stack or {}) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIManager:close(w.widget) end
    end
end, after = 4 })
add({ fn = function(E)
    local ok, err = require("gzreader_homeassistant").connect(plugin(), "127.0.0.1:18095", "ha-test-token")
    E.say("connect ->", tostring(ok), tostring(err))
    House().setTabShown(true)
    require("common/gz_view").set("bookshelf")
end, after = 8 })
add({ fn = function() House().show(plugin()) end, after = 12 })
add({ shot = "desk-1-board" })
add({ fn = function(E)
    local f = card("featured_room")
    check(E, f and f.data.group.header.text == "Living room" and not f.data.here, "the board: Living room featured (the first room with a light), no You're here")
    -- Edit → Featured room → Follow me, the mock's room sensor; no wait, for the tour
    House().setFeatured(plugin(), { mode = "follow", sensor = "sensor.phone_room", fallback = "living_room", dwell = false })
end, after = 10 })
add({ shot = "desk-2-here-living-room" })
add({ fn = function(E)
    local f = card("featured_room")
    check(E, f and f.data.group.header.text == "Living room" and f.data.here == true, "Follow me: the sensor says Living room: You're here on its card")
    set("sensor.phone_room", "Kitchen")
    House().instance:refresh(true)
end, after = 10 })
add({ shot = "desk-3-here-kitchen" })
add({ fn = function(E)
    local f = card("featured_room")
    local rooms = card("rooms_card")
    local names = {}
    for _i, r in ipairs(rooms and rooms.rooms or {}) do names[#names + 1] = r.group.header.text end
    check(E, f and f.data.group.header.text == "Kitchen" and f.data.here == true, "walk to the kitchen: the big card is Kitchen (" .. tostring(f and f.data.group.header.text) .. ")")
    check(E, table.concat(names, ","):find("Living room", 1, true) ~= nil, "…and Living room is among Rooms: " .. table.concat(names, ","))
    set("sensor.phone_room", "not_home")
    House().instance:refresh(true)
end, after = 10 })
add({ shot = "desk-4-away" })
add({ fn = function(E)
    local f = card("featured_room")
    check(E, f and f.data.group.header.text == "Living room" and not f.data.here, "away: the fallback room (Living room), no You're here")
    f.data.room_entry.callback()
end, after = 8 })
add({ shot = "desk-5-room" })
add({ fn = function(E)
    check(E, House().instance.wall_room ~= nil, "a tap on the room's name opens its page")
    require("gzreader_scentview").show(House().instance)
end, after = 14 })
add({ shot = "desk-6-scents-home" })
add({ fn = function(E)
    local SV = require("gzreader_scentview")
    local w = SV.instance
    local tabs = SV.tabsFor(w.pages)
    check(E, #tabs == 2 and tabs[1].id == "personal" and tabs[2].id == "home", "Scents: two tabs, Personal and Home (pages: " .. table.concat(w.pages, ",") .. ")")
    check(E, SV.tabOf(w.page) == "home", "…opened on Home: " .. tostring(w.page))
    -- a tap on the Personal half of the switch
    local z
    for _i, zone in ipairs(w.zones) do if zone.y > 60 and zone.w > 200 and not z then z = zone end end
    w:onGzTap(nil, { pos = { x = z.x + 20, y = z.y + 10 } })
end, after = 8 })
add({ shot = "desk-7-scents-personal" })
add({ fn = function(E)
    local SV = require("gzreader_scentview")
    local w = SV.instance
    check(E, SV.tabOf(w.page) == "personal", "a tap on Personal: " .. tostring(w.page))
    w:turn(1); w:turn(1); w:turn(1); w:turn(1)
    check(E, SV.tabOf(w.page) == "personal", "swipes stay within Personal: " .. tostring(w.page))
    local f = io.open(E.out .. "/desk-checks.txt", "w"); f:write(table.concat(checks, "\n") .. "\n"); f:close()
end, after = 6 })
add({ shot = "desk-8-scents-shelf" })
return s
