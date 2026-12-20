-- A section the hub's AI wrote (gzhub/dailypaper.py's AI sections, a horoscope say): an edition as the hub sends it,
-- with the section at the back (`back`, its stories `ai_written`). The paper's front page has the news; paging to the
-- end reaches the horoscope, last; its story says who wrote it, with no link or QR code. Shots: aisec-1-front,
-- aisec-2-back, aisec-3-back-colour (a colour canvas). Checks in <out>/aisec-checks.txt.
--   GZ_EMU_MODEL=scribe GZ_EMU_TREE=<tree>/koreader ./run.sh paper_ai_section.lua <out>
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
add({ fn = function()
    local UIM = require("ui/uimanager")
    for i = #UIM._window_stack, 1, -1 do
        local w = UIM._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM:close(w) end
    end
end, after = 6 })
local function story(title, text, at) return { title = title, text = text, link = "https://news.example.com/" .. title:gsub("%W", "-"), at = at, source = "Example News" } end
local long = string.rep("The council met for three hours on Monday and agreed on most of it; the rest waits for spring. ", 14)
add({ fn = function(E)
    local Daily = require("gzreader_daily")
    local now = os.time()
    local function sign(name, text) return { title = name, text = text, source = "Written by the hub's AI", ai_written = true, full = true, at = now } end
    local edition = { day = Daily.day(now), at = now, made_by = "hub", failed = {}, sections = {
        { topic = "World", items = { story("Bridge stays open through the winter", long, now - 3600), story("Harvest festival moved indoors", "Rain is forecast.", now - 7200),
            story("Seven ships seen off the northern lighthouse", long, now - 9000) } },
        { topic = "Science", items = { story("A comet returns after four hundred years", long, now - 5000), story("Why moss grows faster on slate", "A short summary only.", now - 9999) } },
        { topic = "Good news", items = { story("A town library reopens on a boat", long, now - 4000) } },
        { topic = "Horoscope", back = true, items = { sign("Aries", "A bright day for new starts: say yes to the small invitation."),
            sign("Taurus", "Patience pays. Finish the thing you began last week before you start another."),
            sign("Gemini", "Talk it through with someone you trust; the answer is simpler than it looked.") } },
    } }
    Daily.arrange(edition, { style = "mixed_good" })
    Daily.keep(edition)
    Daily.tried_at = now
    Daily.store(plugin()).enabled = true
    local titles = {}
    for _i, st in ipairs(Daily.ordered(edition)) do titles[#titles + 1] = st.item.title end
    check(E, table.concat(titles, ","):match("Aries,Taurus,Gemini$") ~= nil, "the AI's section last in the reading order: " .. table.concat(titles, ", "))
    local front = {}
    for _i, f in ipairs(Daily.front(edition, 4)) do front[#front + 1] = f.title end
    check(E, not table.concat(front, ","):find("Aries", 1, true), "the front page's stories are the news: " .. table.concat(front, ", "))
    require("gzreader_dailyscreen").show(plugin())
end, after = 10 })
add({ shot = "aisec-1-front" })
add({ fn = function(E)
    local Paper = require("gzreader_dailyscreen")
    local page = Paper.instance
    local guard = 0
    while page and page.has_next and guard < 40 do guard = guard + 1; page:turn(1) end
    local names = {}
    for _i, b in ipairs(page and page.blocks or {}) do names[#names + 1] = b.story and b.story.item and b.story.item.title or "?" end
    check(E, page and table.concat(names, ","):find("Gemini", 1, true) ~= nil, "paging to the end reaches the horoscope (" .. table.concat(names, ", ") .. ")")
    local last
    for _i, b in ipairs(page and page.blocks or {}) do if b.story and b.story.item and b.story.item.title == "Aries" then last = b.story.item end end
    local text = last and Paper.articleText(last) or ""
    check(E, text:find("Written by the hub's AI", 1, true) ~= nil and not text:find("QR code", 1, true),
        "its story says who wrote it, and has no link or QR code")
end, after = 6 })
add({ shot = "aisec-2-back" })
add({ fn = function(E)
    -- in colour, as a Colorsoft draws it: the section's heading in its colour (a colour canvas)
    local Screen, Device = require("device").screen, require("device")
    Screen.isColorEnabled = function() return true end
    Screen.isColorScreen = function() return true end
    Device.hasColorScreen = function() return true end
    require("gzreader_colour").enabled = function() return true end
    local Paper = require("gzreader_dailyscreen")
    if Paper.instance and Paper.instance.reload then Paper.instance:reload() end
    local guard = 0
    while Paper.instance and Paper.instance.has_next and guard < 40 do guard = guard + 1; Paper.instance:turn(1) end
    local Blitbuffer = require("ffi/blitbuffer")
    local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
    bb:fill(Blitbuffer.COLOR_WHITE)
    local ok, err = pcall(function()
        for _i, w in ipairs(require("ui/uimanager")._window_stack) do w.widget:paintTo(bb, w.x or 0, w.y or 0) end
    end)
    check(E, ok, "in colour: the last page drawn on a colour canvas" .. (ok and "" or (": " .. tostring(err))))
    if ok then bb:writePNG(E.out .. "/aisec-3-back-colour.png") end
    bb:free()
    local f = io.open(E.out .. "/aisec-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
end, after = 6 })
return s
