-- The Recipes tab's cookbook binder (gzreader_recipebinder.lua), a recipe's
-- page in it (gzreader_recipepage.lua) and Cook along (gzreader_cookalong.lua),
-- with demo/mock_mealie.py on 127.0.0.1:18096. The contents, a divider chosen,
-- the next page; a recipe with two ingredients ticked, its next page; Cook
-- along with the timer running; each also painted on a colour canvas
-- (binder-*-colour.png); and the recipe box again when it's the look chosen.
--   python3 -I demo/mock_mealie.py 18096 &
--   GZ_EMU_TREE=<tree>/koreader ./run.sh recipe_binder.lua <out>
local s = { start = 12 }
local function add(t) s[#s + 1] = t end
add({ fn = function()
    local UIManager = require("ui/uimanager")
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIManager:close(w) end
    end
end, after = 4 })
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function Recipes() return require("gzreader_recipes") end
local function tab() return Recipes().instance end
local function binder() return tab() and tab().menu and tab().menu._gz_binder end
local function places()
    local t = {}
    for _i, pl in ipairs(binder() and binder().places or {}) do
        t[#t + 1] = pl.kind .. (pl.kind == "tab" and ("=" .. pl.label .. (pl.chosen and "*" or "")) or "")
    end
    return table.concat(t, " ")
end
local function tap(kind, label)
    for _i, pl in ipairs(binder() and binder().places or {}) do
        if pl.kind == kind and (not label or pl.label == label) and pl.hot then return pl.hot:onTapShop() end
    end
end
--- `widget` painted on an RGB canvas with colour on: <name>.png; how many
--- sampled pixels are coloured.
local function colourShot(E, name, paint)
    local Blitbuffer = require("ffi/blitbuffer")
    local Screen = require("device").screen
    local out = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
    out:fill(Blitbuffer.COLOR_WHITE)
    local ok, err = pcall(paint, out)
    local n = 0
    for y = 0, out:getHeight() - 1, 3 do
        for x = 0, out:getWidth() - 1, 3 do
            local c = out:getPixel(x, y):getColorRGB32()
            if math.abs(c.r - c.g) > 12 or math.abs(c.g - c.b) > 12 then n = n + 1 end
        end
    end
    out:writePNG(E.out .. "/" .. name .. ".png")
    out:free()
    E.say(name, "painted:", tostring(ok), tostring(err or ""), "coloured pixels sampled:", tostring(n))
end
local function withColour(fn)
    local Colour = require("gzreader_colour")
    local was = Colour.enabled
    Colour.enabled = function() return true end
    local ok, res = pcall(fn)
    Colour.enabled = was
    if not ok then error(res) end
    return res
end

add({ fn = function(E)
    local ok, err = require("gzreader_mealie").connect(plugin(), "127.0.0.1:18096", "mealie-test-token")
    E.say("connect ->", tostring(ok), tostring(err))
    Recipes().setTabShown(true)
    require("common/gz_view").set("bookshelf")
    require("gzreader_recipebinder").setLook("binder")
end, after = 8 })
add({ fn = function() Recipes().show(plugin()) end, after = 12 })
add({ shot = "binder-1-contents" })
add({ fn = function(E)
    E.say("binder: drawn:", tostring(binder() ~= nil), "page", tostring(tab().menu.page), "of", tostring(tab().menu.page_num))
    E.say("binder: places:", places())
    local page = binder()
    colourShot(E, "binder-1-contents-colour", function(out)
        local was = page.colour
        page.colour = true
        page:paintTo(out, 0, 0)
        page.colour = was
    end)
    tap("tab", (tab().cats and tab().cats[1] and tab().cats[1].name) or "All")
end, after = 10 })
add({ shot = "binder-2-divider" })
add({ fn = function(E)
    E.say("binder: after a divider:", places())
    tap("tab", "All")
end, after = 10 })
add({ fn = function(E)
    E.say("binder: All again, pages:", tostring(tab().menu.page_num))
    tap("corner")
end, after = 8 })
add({ shot = "binder-3-next-page" })
local page
add({ fn = function(E)
    E.say("binder: page now", tostring(tab().menu.page))
    local r = require("gzreader_mealie"):new(plugin().store.mealie):fetchRecipe("apple-pie")
    page = Recipes().showRecipe(r)
    E.say("recipe page: is the binder's:", tostring(page.pages ~= nil and page.stamp_rows ~= nil), "pages", tostring(page.pages and #page.pages),
        "lines", tostring(page.rows and #page.rows), "sticky", tostring(page.on_sticky), "stamps", table.concat(page.stamps or {}, "|"))
end, after = 10 })
add({ fn = function() page:tick(1); page:tick(3) end, after = 6 })
add({ shot = "binder-4-recipe" })
add({ fn = function(E)
    local r = page.recipe
    colourShot(E, "binder-4-recipe-colour", function(out)
        withColour(function()
            local p2 = require("gzreader_recipepage").Page:new{ recipe = r }
            p2:paintTo(out, 0, 0)
        end)
    end)
    page:turn(1)
end, after = 6 })
add({ shot = "binder-5-recipe-next" })
local cook
add({ fn = function(E)
    E.say("recipe page: page", tostring(page.page), "of", tostring(#page.pages))
    page:turn(-1)
    cook = require("gzreader_cookalong").show(page.recipe)
    cook:go(#cook.steps - 1)
    local Cook = require("gzreader_cookalong")
    E.say("cook along: steps", tostring(#cook.steps), "at", tostring(cook.at), "timer min", tostring(Cook.timer and Cook.left(Cook.timer, Cook.now()) / 60))
end, after = 8 })
add({ shot = "binder-6-cook" })
add({ fn = function(E)
    cook:toggle()
    local Cook = require("gzreader_cookalong")
    E.say("cook along: running", tostring(Cook.running(Cook.timer)))
    colourShot(E, "binder-6-cook-colour", function(out)
        withColour(function()
            local was = Cook.page
            local c2 = Cook.Page:new{ recipe = cook.recipe, at = cook.at }
            c2:paintTo(out, 0, 0)
            Cook.page = was
        end)
    end)
end, after = 6 })
add({ shot = "binder-7-cook-running" })
add({ fn = function(E)
    local Cook = require("gzreader_cookalong")
    cook:toggle()
    cook:go(1 - cook.at)
    E.say("cook along: back at step", tostring(cook.at), "needs:", table.concat(Cook.needs(cook.steps[1].text, cook.ings), "|"))
end, after = 6 })
add({ shot = "binder-7b-cook-first-step" })
add({ fn = function(E)
    local Cook = require("gzreader_cookalong")
    E.say("cook along: paused, running", tostring(Cook.running(Cook.timer)), "left min", tostring(Cook.left(Cook.timer, Cook.now()) / 60))
    cook:onGzClose()
    page:onGzClose()
    require("gzreader_recipebinder").setLook("box")
    tab():redraw(true)
end, after = 10 })
add({ shot = "binder-8-box-look" })
add({ fn = function(E)
    E.say("box look: binder drawn:", tostring(binder() ~= nil), "box drawn:", tostring(tab().menu._gz_box ~= nil))
    require("gzreader_recipebinder").setLook("binder")
end, after = 2 })
return s
