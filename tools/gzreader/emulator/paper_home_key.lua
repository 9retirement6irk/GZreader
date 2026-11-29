-- The Home key leaves the daily paper (gzreader_dailyscreen.lua) for Home, from the
-- paper itself, from a story read from it, and from its puzzles; Back still closes
-- only what's on top. Kindles with a Home key: k3 (keyboard), kt (Kindle Touch's
-- Home button).
--   GZ_EMU_MODEL=k3|kt GZ_EMU_TREE=<tree>/koreader ./run.sh paper_home_key.lua <out>
-- Checks in <out>/paper_home_key-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
add({ fn = function()
    local UIM = require("ui/uimanager")
    for i = #UIM._window_stack, 1, -1 do
        local w = UIM._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM:close(w) end
    end
end, after = 6 })
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function UIM() return require("ui/uimanager") end
local checks = {}
local function check(E, ok, msg)
    checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg
    E.say(checks[#checks])
end
--- The windows above the file manager, by name, top first.
local function above()
    local fm = require("apps/filemanager/filemanager").instance
    local names, base = {}, 0
    for i, w in ipairs(UIM()._window_stack) do if w.widget == fm then base = i end end
    for i = #UIM()._window_stack, base + 1, -1 do
        local w = UIM()._window_stack[i].widget
        names[#names + 1] = tostring(w.name or "?")
    end
    return names
end
--- Is the paper, a story from it or its puzzles still a window?
local function paperUp()
    local Paper = require("gzreader_dailyscreen")
    local Pz = package.loaded["gzreader_puzzlescreen"]
    for _i, w in ipairs(UIM()._window_stack) do
        local wd = w.widget
        if wd == Paper.instance or wd.name == "gz_daily_article" or (Pz and Pz.instance and wd == Pz.instance) then return true end
    end
    return false
end
local function atHome() return require("gzreader_opentiming").windowIs(UIM()._window_stack) == "Home" end
local function item(title, text, hours)
    return "<item><title>" .. title .. "</title><link>https://news.example.com/" .. title:gsub("%W", "-") .. "</link>"
        .. '<enclosure url="https://img.example.com/' .. title:gsub("%W", "-") .. '.png" type="image/png"/>' .. "<description><![CDATA["
        .. text .. "]]></description><pubDate>" .. os.date("!%a, %d %b %Y %H:%M:%S GMT", os.time() - hours * 3600) .. "</pubDate></item>"
end
local long = string.rep("<p>" .. string.rep("The lighthouse keeper counted the ships again, and again there were seven. ", 12) .. "</p><p>"
    .. string.rep("Nobody on the island could say where the seventh had come from. ", 10) .. "</p>", 5) -- (longer than a screen: it scrolls)
local BODIES = {
    world = "<rss><channel><title>Example World</title>"
        .. item("Seven ships seen off the northern lighthouse, where six were expected by everyone", long, 2)
        .. item("Council votes to keep the old bridge open through the winter", "The vote was nine to four.", 5)
        .. item("Harvest festival moved indoors", "Rain is forecast.", 9) .. "</channel></rss>",
    science = "<rss><channel><title>Example Science</title>"
        .. item("A comet returns after four hundred years", long, 3)
        .. item("Why moss grows faster on old slate roofs", "A short summary only.", 20) .. "</channel></rss>",
}
local short = "<p>The committee met for three hours on Monday and agreed on most of it; the rest waits for spring, when the road is open again and the surveyors can get up to the pass.</p>"
for _i, t in ipairs({ { "tech", "Technology", "A pocket radio that tunes itself|The last typewriter repair shop takes on an apprentice|Old cables, new tricks: copper carries more than anyone thought|A clock that loses a second every hundred years" },
        { "books", "Books", "The novel that took forty years to finish|Why we reread|A library on a boat calls at twelve islands|Notes found in the margins of a borrowed atlas" },
        { "odd", "Curiosities", "The town that moved its church by rail|A staircase to nowhere, and the man who built it|How the pretzel got its knot" } }) do
    local parts, n = { "<rss><channel><title>Example " .. t[2] .. "</title>" }, 0
    for title in t[3]:gmatch("[^|]+") do n = n + 1; parts[#parts + 1] = item(title, n % 2 == 0 and long or short, n + 1) end
    BODIES[t[1]] = table.concat(parts) .. "</channel></rss>"
end
add({ fn = function(E)
    local Daily = require("gzreader_daily")
    local p = plugin()
    Daily.store(p).enabled = true
    local edition = Daily.build({
        { url = "world", name = "Example World", topic = "World" },
        { url = "science", name = "Example Science", topic = "Science" },
        { url = "tech", name = "Example Tech", topic = "Technology" },
    }, os.time(), function(url) return BODIES[url] end)
    Daily.keep(edition)
    Daily.tried_at = os.time()
    E.paper = require("gzreader_dailyscreen").show(p)
end, after = 6 })
add({ shot = "home-1-paper" })
add({ fn = function(E)
    check(E, E.paper and paperUp(), "the paper is open (" .. table.concat(above(), ", ") .. ")")
end, after = 1 })
add({ key = "Home", after = 6 })
add({ shot = "home-2-home" })
add({ fn = function(E)
    check(E, not paperUp() and atHome(), "Home key on the paper: back on Home (" .. table.concat(above(), ", ") .. ")")
    E.paper = require("gzreader_dailyscreen").show(plugin())
end, after = 5 })
add({ fn = function(E) E.paper:open(1) end, after = 6 })
add({ shot = "home-3-story" })
add({ fn = function(E)
    local top = UIM()._window_stack[#UIM()._window_stack].widget
    check(E, top.name == "gz_daily_article", "a story read from the paper")
end, after = 1 })
-- (Back: the Kindle 3's key; the Kindle Touch has only Home, and the story's ✕)
if os.getenv("GZ_EMU_MODEL") == "k3" then
    add({ key = "Back", after = 5 })
    add({ fn = function(E)
        local top = UIM()._window_stack[#UIM()._window_stack].widget
        check(E, top == E.paper, "Back from the story: the paper again (Back still closes only what's on top)")
        E.paper:open(1)
    end, after = 6 })
end
add({ key = "Home", after = 6 })
add({ shot = "home-4-home-from-story" })
add({ fn = function(E)
    check(E, not paperUp() and atHome(), "Home key on a story: the story and the paper closed, Home (" .. table.concat(above(), ", ") .. ")")
    E.paper = require("gzreader_dailyscreen").show(plugin())
    require("gzreader_puzzlescreen").show(plugin(), "words")
end, after = 6 })
add({ shot = "home-5-puzzles" })
add({ fn = function(E)
    local top = UIM()._window_stack[#UIM()._window_stack].widget
    check(E, top ~= E.paper and paperUp(), "the paper's puzzles opened over it")
end, after = 1 })
add({ key = "Home", after = 6 })
add({ fn = function(E)
    check(E, not paperUp() and atHome(), "Home key on the puzzles: the puzzles and the paper closed, Home (" .. table.concat(above(), ", ") .. ")")
    local f = io.open(E.out .. "/paper_home_key-checks.txt", "w")
    f:write(table.concat(checks, "\n") .. "\n")
    f:close()
end, after = 1 })
return s
