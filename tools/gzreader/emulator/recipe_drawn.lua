-- A drawn recipe (the Recipes tab's New recipe → Draw it), with
-- demo/mock_mealie.py on 127.0.0.1:18096: the drawing screen on the Notes
-- tab's Recipe template, a few lines written with the pen, Done; Mealie's AI can't read it the
-- first time (kept, Try again offered), then it can: the recipe made and the
-- drawing attached to it.
--   python3 -I demo/mock_mealie.py 18096 &
--   GZ_EMU_MODEL=scribe GZ_EMU_TREE=<tree>/koreader ./run.sh recipe_drawn.lua <out>
-- Checks go to <out>/recipe-drawn-checks.txt; the page as sent, <out>/recipe-drawn-sent.png.
local s = { start = 12 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(E, ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what; E.say(lines[#lines]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function Recipes() return require("gzreader_recipes") end
local function tab() return Recipes().instance end
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local function screen() return find("gz_drawscreen") end
local function mctl(path) os.execute("curl -s -X POST 'http://127.0.0.1:18096" .. path .. "' > /dev/null") end
local function mstate()
    local p = io.popen("curl -s http://127.0.0.1:18096/__state"); local o = p:read("*a"); p:close()
    return require("gzreader_json").decode(o) or {}
end
local W, H
-- a written line: little loops along it, as handwriting is (fx0..fx1 across, at fy)
local function writing(fx0, fy, fx1)
    local out = {}
    local n = math.floor((fx1 - fx0) * 90)
    for i = 0, n do
        local t = i / n
        local x = W * (fx0 + (fx1 - fx0) * t) + 7 * math.cos(i * 1.7)
        local y = H * fy - 9 * math.abs(math.sin(i * 0.85)) - 3 * math.sin(i * 1.7)
        out[#out + 1] = { math.floor(x), math.floor(y) }
    end
    return out
end
add({ fn = function()
    local Device = require("device")
    W, H = Device.screen:getWidth(), Device.screen:getHeight()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
end, after = 4 })
add({ fn = function(E)
    mctl("/__reset")
    local ok, err = require("gzreader_mealie").connect(plugin(), "127.0.0.1:18096", "mealie-test-token")
    E.say("connect ->", tostring(ok), tostring(err))
    Recipes().show(plugin())
end, after = 10 })
add({ fn = function(E)
    local d = tab():newRecipe()
    local t = {}
    for _i, r in ipairs(d.buttons) do t[#t + 1] = r[1].text end
    check(E, table.concat(t, "|"):find("Draw it", 1, true) ~= nil, "New recipe offers Draw it (" .. table.concat(t, "|") .. ")")
end, after = 4 })
add({ shot = "recipe-drawn-1-ways" })
add({ fn = function()
    UIM():close(top())
    tab():drawRecipe()
end, after = 8 })
add({ fn = function(E)
    local d = screen()
    local P = require("gzreader_notepaper")
    local bg = d and d.sketch and d.sketch.base and P.background(d.sketch.base)
    check(E, d ~= nil and bg ~= nil and bg.locked == true and d.sketch:paper() == "other",
        "Draw it: the drawing screen, on the Notes tab's Recipe template (its page the locked background, " .. tostring(d and d.sketch and d.sketch:paper()) .. ")")
    -- where the card's parts are on the screen: the page is fitted to the canvas
    local pr = d and d.sketch:pageRect() or { x = 0, y = 0, w = W, h = H }
    local c = d and d.canvas or { x = 0, y = 0 }
    local r = { x = (c.x or 0) + pr.x, y = (c.y or 0) + pr.y, w = pr.w, h = pr.h }
    E.at = function(px, py) return (r.x + r.w * px / P.W) / W, (r.y + r.h * py / P.H) / H end
end, after = 2 })
-- the name, how many and the times, three ingredients, two steps
local writes = {
    { 90, 165, 600 }, { 130, 260, 300 }, { 460, 260, 620 }, { 790, 260, 950 },
    { 100, 375, 420 }, { 100, 412, 380 }, { 100, 449, 450 },
    { 120, 813, 900 }, { 120, 887, 760 },
}
for i, w in ipairs(writes) do
    add({ fn = function(E)
        local x0, y = E.at(w[1], w[2])
        local x1 = E.at(w[3], w[2])
        E.pen(writing(x0, y, x1), 0.5)
    end, after = 2 })
end
add({ shot = "recipe-drawn-2-written" })
add({ fn = function(E)
    local d = screen()
    check(E, d and #d.sketch:live() == #writes, "the lines written (" .. tostring(d and #d.sketch:live()) .. " strokes)")
    -- Mealie's AI can't read it this time
    mctl("/__ai?mode=fail")
    d:done()
end, after = 10 })
add({ shot = "recipe-drawn-3-not-read" })
add({ fn = function(E)
    local kept = Recipes().drawnPages()
    local t = top()
    check(E, #kept == 1 and t and t.title and t.title:find("couldn't read", 1, true) ~= nil, "the AI couldn't read it: it says so, the drawing kept")
    if kept[1] then os.execute("cp '" .. kept[1].path .. "' '" .. E.out .. "/recipe-drawn-sent.png'") end
    mctl("/__ai?mode=on")
    for _i, row in ipairs(t.buttons or {}) do if row[1].text == "Try again" then row[1].callback() end end
end, after = 12 })
add({ shot = "recipe-drawn-4-made" })
add({ fn = function(E)
    local st = mstate()
    local d = st.drawn and st.drawn[#st.drawn]
    check(E, d and #d.images == 1 and d.images[1].png and d.path == "/api/recipes/create/ai", "sent to Mealie's Import with AI as a PNG")
    check(E, st.assets and #st.assets == 1 and st.assets[1].name == "Drawing" and st.assets[1].slug == "drawn-pancakes", "the drawing attached to the new recipe")
    local t = top()
    check(E, t and (t.recipe and t.recipe.name == "Drawn pancakes" or t.title == "Drawn pancakes"), "the new recipe opens")
    check(E, #Recipes().drawnPages() == 0, "the drawing not kept once Mealie has it")
    local f = io.open(E.out .. "/recipe-drawn-checks.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
end, after = 2 })
return s
