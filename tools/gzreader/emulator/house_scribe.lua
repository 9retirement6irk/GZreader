-- House on a touch Kindle. Run with demo/mock_homeassistant.py on 127.0.0.1:18095.
local s = { start = 10 }
local function add(fn, after) s[#s + 1] = { fn = fn, after = after or 2 } end
local function shot(name)
    s[#s + 1] = { shot = name }
    if name == "board" or name == "editor" or name == "many" then
        add(function(E)
            local colour = require("gzreader_colour")
            local screen = require("device").screen
            local bb = require("ffi/blitbuffer")
            local canvas = bb.new(screen:getWidth(), screen:getHeight(), bb.TYPE_BBRGB32)
            local enabled = colour.enabled
            colour.enabled = function() return true end
            local menu = require("gzreader_house").instance.menu
            menu:updateItems()
            for _, w in ipairs(require("ui/uimanager")._window_stack) do w.widget:paintTo(canvas, w.x or 0, w.y or 0) end
            canvas:writePNG(E.out .. "/" .. name .. "-colour.png")
            canvas:free()
            colour.enabled = enabled
            menu:updateItems()
        end)
    end
end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function tab() return require("gzreader_house").instance end
local function wall() return assert(tab().menu._gz_wall) end
local function tap(kind, tag, title)
    add(function(E)
        local page = wall()
        for _, card in ipairs(page.cards) do
            if card.kind == kind and (not title or card.data.title == title) then
                local z = assert(page.by_card[card][tag])
                return E.tap({ page.dimen.x + z.x + z.w / 2, page.dimen.y + z.y + z.h / 2 })
            end
        end
        error("No " .. kind .. " " .. tostring(title))
    end)
end
add(function()
    local ui = require("ui/uimanager")
    for _, w in ipairs(ui._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then ui:close(w.widget) end
    end
    assert(require("gzreader_homeassistant").connect(plugin(), "127.0.0.1:18095", "ha-test-token"))
    require("gzreader_house").setTabShown(true)
end, 5)
add(function() require("gzreader_house").show(plugin()) end, 10)
add(function(E)
    local m = tab().menu
    E.say("House", m.page_num, wall().w, wall().h, m.available_height, wall().dimen.y)
    if tab().tick then require("ui/uimanager"):unschedule(tab().tick) end
end)
shot("board")
tap("header", "edit")
shot("editor")
tap("editor_row", "row", "Garage")
tap("editor_row", "row", "Living room")
shot("devices")
tap("editor_row", "row", "Floor lamp")
tap("editor_header", "back")
shot("changed")
tap("editor_row", "row", "Featured room")
shot("featured")
add(function(E)
    assert(tab().editing == "featured")
    E.say("ok   featured room picker")
end)
tap("editor_header", "done")
shot("saved")
tap("featured_room", "header")
shot("room")
tap("header", "back")
add(function(E)
    local H = require("gzreader_house")
    local st = plugin().store.homeassistant
    assert(H.boardHidden(plugin()).garage and st.hidden["light.floor_lamp"] and not tab().editing)
    E.say("ok   card and device hidden")
    st.board_hidden, st.hidden = nil, nil
    local house = tab().house
    local rooms = {}
    for _, r in ipairs(house.rooms) do rooms[#rooms + 1] = r end
    for i, name in ipairs({ "Office", "Family room", "Bedroom", "Hall", "Workshop", "Basement", "Dining room", "Patio", "Gym", "Study", "Laundry", "Guest bedroom" }) do
        rooms[#rooms + 1] = { id = "area" .. i, name = name,
            entities = { { id = "light.test" .. i, name = name .. " light", state = i % 2 == 0 and "on" or "off", domain = "light" } } }
    end
    house.rooms = rooms
    tab():redraw()
end)
shot("many")
add(function(E)
    assert(tab().menu.page_num == 1)
    E.say("ok   many rooms", wall().h, tab().menu._gz_wall_scroll and "scrolls" or "fits")
end)
tap("header", "edit")
add(function(E)
    local d = wall().dimen
    E.swipe(d.w / 2, d.y + d.w * 0.85, d.w / 2, d.y + d.w * 0.18, 0.6)
end)
shot("scrolled")
add(function(E)
    local scroller = tab().menu._gz_wall_scroll
    assert(scroller and scroller:getScrolledOffset().y > 0)
    E.say("ok   swiped to more rooms in the same editor")
end)
return s
