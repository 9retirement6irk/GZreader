-- Deal, bid, choose cards and reach Michigan Rummy using the offline table.
local s = { start = 14 }
local function add(step) s[#s+1] = step end
local function ui() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end

add({ fn = function(E)
    for i = #ui()._window_stack, 1, -1 do
        local w = ui()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then ui():close(w) end
    end
    plugin().store.practice = {}
    E.w = require("gzreader_practice").open(plugin(), "tripoly", "versus")
    assert(E.w.room.practice.scores[1] == 92)
end, after = 2 })
add({ shot = "deal" })
add({ fn = function(E)
    local w = E.w
    w:act("sell")
    w:act("bid:10")
    assert(w.room.practice.phase == "choose")
    w:act("suit:H")
    assert(w.room.practice.phase == "poker")
end, after = 2 })
add({ shot = "poker" })
add({ fn = function(E)
    local device, bb = require("device"), require("ffi/blitbuffer")
    local screen = device.screen
    local function yes() return true end
    screen.isColorEnabled, screen.isColorScreen, device.hasColorScreen = yes, yes, yes
    require("gzreader_colour").enabled = yes
    local canvas = bb.new(screen:getWidth(), screen:getHeight(), bb.TYPE_BBRGB32)
    canvas:fill(bb.COLOR_WHITE)
    E.w:paintTo(canvas, 0, 0)
    canvas:writePNG(E.out .. "/colour.png")
    canvas:free()
    local w = E.w
    w:act("pick:" .. w.room.practice.five[1][1])
    assert(#w.room.practice.five[1] == 4)
    w:act("best")
    w:act("call")
    assert(w.room.practice.phase == "show")
end, after = 2 })
add({ shot = "showdown" })
add({ fn = function(E)
    E.w:act("rummy")
    assert(E.w.room.practice.phase == "rummy")
    E.say("ok   Tripoly deal, bidding, poker and Michigan Rummy")
end, after = 2 })
add({ shot = "rummy" })
return s
