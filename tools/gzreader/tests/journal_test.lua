-- Journal entries (gzreader_journal.lua) are written exactly as the Memos
-- fork's journaling mode writes them (github.com/9retirement6irk/memos,
-- web/src/lib/journal): its Insights read an entry from a Kindle like one of
-- its own. journal_reference.json is what the fork's own code gives for the
-- same input (composeEntry, feelingsNear, tagSegment, normalizePrefix,
-- mindTags at efc83d2b, 2026-12-05: goals met and the weather as tags; made
-- with Node, esbuild bundling its entry.ts, mood.ts, tags.ts and en.json).
--   luajit journal_test.lua <gzreader.koplugin> <tests lib>
local PLUGIN, LIB = arg[1], arg[2]
package.path = PLUGIN .. "/?.lua;" .. LIB .. "/?.lua;" .. package.path
local HERE = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") or "."

local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end
local function show(s) return (tostring(s):gsub("\n", "\\n")) end

package.preload["gettext"] = function() return function(t) return t end end
local dkjson = require("dkjson")
local Journal = require("gzreader_journal")
local f = assert(io.open(HERE .. "/journal_reference.json"))
local REF = dkjson.decode(f:read("*a"))
f:close()

local P = { moodTagPrefix = "mood/", feelingTagPrefix = "felt/", impactTagPrefix = "impact/", activityTagPrefix = "did/",
    goalTagPrefix = "goals/", weatherTagPrefix = "weather/" }
local function with(t) for k, v in pairs(P) do if t[k] == nil then t[k] = v end end return t end
local function same(name, got) check(got == REF[name], name .. ": as the fork writes it … " .. show(got)) end

print("== an entry, as Memos' journaling mode writes it")
same("full", Journal.compose(with{ heading = "Sunday, November 15, 2026", prompt = "What made you smile?", body = "  A long walk.\n\nThen tea.  ",
    goals = { { label = "Read 20 pages", done = true }, { label = "Stretch", done = false } }, weather = { temperature = 37, unit = "fahrenheit", kind = "clear" },
    mind = { valence = "pleasant", kind = "today", feelings = { "grateful", "calm" }, impacts = { "work", "family" } }, mindKind = "today",
    activities = { "reading", "walk" } }))
same("moodOnly", Journal.compose(with{ body = "", goals = {}, mind = { valence = "very-unpleasant", kind = "now", feelings = {}, impacts = {} },
    mindKind = "today", activities = {} }))
same("bodyOnly", Journal.compose(with{ prompt = "What did you learn?", body = "Lua patterns.", goals = {},
    mind = { feelings = { "happy" }, impacts = { "work" } }, mindKind = "today", activities = {} }))
same("promptNoBody", Journal.compose(with{ prompt = "What did you learn?", body = "   ", goals = {},
    mind = { valence = "neutral", feelings = { "nope", "indifferent" }, impacts = { "night-shifts", "weather", "a/b", "" } }, mindKind = "now", activities = { "music" } }))
same("prefixes", Journal.compose{ moodTagPrefix = " My Mood //x ", feelingTagPrefix = "", impactTagPrefix = "Why", activityTagPrefix = "Did It/Today/",
    goalTagPrefix = " Met/Goals ", weatherTagPrefix = "Sky", body = "",
    goals = { { label = "Worked out!", done = true }, { label = "worked  out", done = true }, { label = "Read", done = false }, { label = "???", done = true } },
    weather = { temperature = -3.5, unit = "celsius", kind = "snow" },
    mind = { valence = "slightly-pleasant", feelings = { "proud" }, impacts = { "self-care" } }, mindKind = "today",
    activities = { "a-walk" } })
same("noPrefixes", Journal.compose(with{ body = "Quiet.", goals = { { label = "Read", done = true } }, goalTagPrefix = "", weatherTagPrefix = "",
    weather = { temperature = 51.4, unit = "fahrenheit", kind = "partly-cloudy" }, mindKind = "today", activities = {} }))
same("goalsWeather", Journal.compose(with{ body = "", goals = { { label = "Read 20 pages", done = true }, { label = "Stretch", done = true } },
    weather = { temperature = 50.5, unit = "fahrenheit", kind = "thunderstorm" }, mindKind = "today", activities = {} }))
check(Journal.weatherTag({ temperature = 20, unit = "celsius", kind = "sleet" }, "weather/") == nil
    and Journal.weatherTag({ unit = "celsius", kind = "rain" }, "weather/") == nil,
    "a sky the fork doesn't know, or no temperature: no weather tag")
same("empty", Journal.compose(with{ body = "", goals = {}, mindKind = "today", activities = {} }))
check(table.concat(Journal.mindTags({ valence = "pleasant", feelings = {}, impacts = {} }, "now", P), " ") == table.concat(REF.mind, " "),
    "a mood without its kind said: the kind given (" .. table.concat(REF.mind, " ") .. ")")
check(#Journal.mindTags({ feelings = { "happy" }, impacts = { "work" } }, "today", P) == 0, "no step chosen: no mood tags at all (feelings and causes describe a step)")

print("== tags and prefixes")
local segs = { "Self Care", " A/B  c ", "Rock & Roll!", "über-Cool__x", "--a--", "C++" }
for i, label in ipairs(segs) do
    check(Journal.tagSegment(label) == REF.seg[i], "tag from “" .. label .. "”: " .. REF.seg[i] .. " … " .. Journal.tagSegment(label))
end
local pres = { "mood/", "Mood", "/a//b/", "", " My Mood //x " }
for i, pre in ipairs(pres) do
    check(Journal.normalizePrefix(pre) == REF.pre[i], "prefix “" .. pre .. "”: “" .. REF.pre[i] .. "” … " .. Journal.normalizePrefix(pre))
end

print("== the feeling words offered: the nearest to the step first")
for _i, v in ipairs(Journal.VALENCES) do
    check(table.concat(Journal.feelingsNear(v), ",") == table.concat(REF.near[v], ","), v .. ": " .. table.concat(REF.near[v], ", ", 1, 5) .. "…")
end
check(table.concat(Journal.feelingsNear(nil), ",") == table.concat(REF.near_none, ","), "no step: all of them, the nearest to neutral first")
local n = 0
for _ in pairs(Journal.FEELINGS) do n = n + 1 end
check(n == 38 and #Journal.IMPACTS == 18 and #Journal.WEATHER_KINDS == 9 and #Journal.VALENCES == 7 and #Journal.PROMPTS == 20 and Journal.SUGGESTED_FEELINGS == 10,
    "38 feeling words, 18 causes, 7 steps, 20 prompts; 10 words offered")
check(table.concat(Journal.PROMPTS, "\n") == table.concat(REF.prompts, "\n"),
    "the prompts: the fork's twenty (journal.prompt.p1 to p20), word for word and in its order")
check(Journal.valenceScore("very-unpleasant") == -1 and Journal.valenceScore("neutral") == 0 and Journal.valenceScore("very-pleasant") == 1,
    "the steps run from -1 to 1")

print("== settings: the fork's, or the defaults (stock Memos)")
local d = Journal.settings(nil)
local ids = {}
for i, a in ipairs(d.activities) do ids[i] = a.id .. "=" .. a.label end
check(d.space == "" and d.moodTagPrefix == "mood/" and d.feelingTagPrefix == "felt/" and d.impactTagPrefix == "impact/" and d.activityTagPrefix == "did/"
    and d.showPrompt == true and d.dateHeading == false and #d.goals == 0
    and table.concat(ids, ",") == "work=Work,exercise=Exercise,family=Family,reading=Reading,music=Music,friends=Friends,travel=Travel,gaming=Gaming,drawing=Drawing",
    "no settings (stock Memos): the fork's defaults: " .. table.concat(ids, ","))
local s = Journal.settings{ space = "spaces/journal", moodTagPrefix = "m/", activities = { { id = "walk", label = "A walk", icon = "tree" }, { id = "nap" }, "junk", { label = "no id" } },
    goals = { "Read", 5, "" }, hiddenImpacts = { "dating", "money" }, showPrompt = false, dateHeading = true, reminderToken = "secret", view = { own = true },
    defaultCity = "Boston, MA" }
check(s.space == "spaces/journal" and s.moodTagPrefix == "m/" and s.feelingTagPrefix == "felt/" and #s.activities == 2 and s.activities[1].label == "A walk"
    and s.activities[2].label == "Nap" and #s.goals == 1 and s.goals[1] == "Read" and s.showPrompt == false and s.dateHeading == true,
    "the server's settings: the space, prefixes, activities (a label from the id when it has none), goals, prompt and heading switches")
check(s.reminderToken == nil and s.view == nil and s.defaultCity == "Boston, MA" and s.activities[1].icon == "tree" and s.activities[2].icon == "star",
    "…and nothing else kept (no tokens; the default city, since 2026-11-19, for the weather); each activity its icon (a star for none)")
check(Journal.settings{ space = "spaces/a b\" || true" }.space == "" and Journal.settings{ space = 5 }.space == "", "a space name that isn't one: none")
local imp = Journal.impacts(s)
check(#imp == 16 and imp[1] == "community" and not table.concat(imp, ","):find("dating") and not table.concat(imp, ","):find("money"),
    "settings from before the causes could be edited: all but the ones you'd hidden")
local mine_c = Journal.settings{ impacts = { { id = "work" }, { id = "night-shifts", label = "Night shifts" }, { id = "work" }, { id = "a/b" }, { label = "x" }, "junk" },
    hiddenImpacts = { "work" }, goalTagPrefix = "met/", weatherTagPrefix = "" }
check(table.concat(Journal.impacts(mine_c), ",") == "work,night-shifts" and Journal.impactLabel(mine_c, "night-shifts") == "Night shifts"
    and Journal.impactLabel(mine_c, "work") == "Work" and Journal.impactLabel(mine_c, "gone-now") == "gone-now",
    "your list of causes (the fork, 2026-12-04): in your order, your own by your name; it wins over the old hidden list")
check(mine_c.goalTagPrefix == "met/" and mine_c.weatherTagPrefix == "" and d.goalTagPrefix == "goals/" and d.weatherTagPrefix == "weather/"
    and #Journal.impacts(d) == 18, "the goal and weather prefixes: yours (an empty one writes none), else goals/ and weather/")

print("== an entry from the journal screen")
local st = { valence = "pleasant", kind = "now", feelings = {}, impacts = {}, activities = {}, goals = {}, body = "", prompt = Journal.PROMPTS[2] }
check(Journal.isEmpty{ feelings = {}, impacts = {}, activities = {}, goals = {}, body = "  \n" } and not Journal.isEmpty(st)
    and not Journal.isEmpty{ activities = { "work" }, goals = {}, body = "" } and not Journal.isEmpty{ activities = {}, goals = { [2] = true }, body = "" }
    and not Journal.isEmpty{ activities = {}, goals = {}, body = "x" },
    "empty until a step, an activity, a goal or words are there")
check(Journal.toggle(st.feelings, "grateful") == true and Journal.toggle(st.feelings, "calm") == true and Journal.toggle(st.feelings, "proud") == true
    and Journal.toggle(st.feelings, "calm") == false and table.concat(st.feelings, ",") == "grateful,proud" and Journal.has(st.feelings, "proud")
    and not Journal.has(st.feelings, "calm"), "choices are kept in the order chosen; a second tap takes one out")
Journal.toggle(st.impacts, "work")
Journal.toggle(st.activities, "walk")
st.goals[1] = true
st.body = "Sun on the porch."
local t = os.time{ year = 2026, month = 11, day = 5, hour = 9 }
check(Journal.entry(st, s, t) == "## Thursday, November 5, 2026\n\nSun on the porch.\n\n#m/pleasant #m/now #felt/grateful #felt/proud #impact/work #did/walk #goals/read\n",
    "with your settings (a date heading, no prompt, your prefix, the goal met as a tag): " .. show(Journal.entry(st, s, t)))
st.weather = { temperature = 56.4, unit = "fahrenheit", kind = "partly-cloudy" }
local tail = "#did/walk #goals/read #weather/partly-cloudy/56f\n"
check(Journal.entry(st, s, t):sub(-#tail) == tail,
    "…the weather a tag too, last (the fork's #weather/<sky>/<temperature>): " .. show(Journal.entry(st, s, t)))
s.addWeather = false
check(not Journal.entry(st, s, t):find("weather/", 1, true), "…none when you've turned the weather off")
s.addWeather = true
st.weather = nil
check(Journal.entry(st, Journal.settings(nil), t) == "> What made you smile?\n\nSun on the porch.\n\n#mood/pleasant #mood/now #felt/grateful #felt/proud #impact/work #did/walk\n",
    "with the defaults: the prompt quoted above the words, no heading: " .. show(Journal.entry(st, Journal.settings(nil), t)))
check(Journal.heading(t) == "Thursday, November 5, 2026", "the date heading: " .. Journal.heading(t))
check(Journal.words("current-events") == "Current events" and Journal.words("self-care") == "Self care", "ids read as words")

-- the web's look: activities' icons, the mood read from a note's tags, the faces
local d = Journal.settings(nil)
check(d.activities[1].icon == "briefcase" and d.activities[4].icon == "book-open" and d.activities[9].icon == "palette",
    "the default activities with the fork's icons")
local mine = Journal.settings({ activities = { { id = "walk", label = "Walk", icon = "tree" }, { id = "x", icon = "rocket" }, { id = "y" } } })
check(mine.activities[1].icon == "tree" and mine.activities[2].icon == "star" and mine.activities[3].icon == "star",
    "your activities' icons; one GZreader doesn't have, or none: a star (as the web)")
check(Journal.valenceFromTags({ "journal", "mood/pleasant", "mood/today" }) == "pleasant"
    and Journal.valenceFromTags({ "Mood/Very-Unpleasant" }) == "very-unpleasant"
    and Journal.valenceFromTags({ "m/now", "m/great" }, "m") == "very-pleasant"
    and Journal.valenceFromTags({ "mood/okay" }) == "neutral"
    and Journal.valenceFromTags({ "moody/pleasant", "mood/today" }) == nil and Journal.valenceFromTags(nil) == nil,
    "the mood from a note's tags, as the web reads it (your prefix, any case, the five old faces)")
package.preload["ffi/blitbuffer"] = function() return { Color8 = function(v) return v end } end
package.preload["ui/geometry"] = function() return { new = function(_s, o) return o end } end
package.preload["ui/widget/widget"] = function() local c = {}; function c:extend(o) o = o or {}; o.__index = o; function o:new(x) return setmetatable(x or {}, o) end; return o end; return c end
local MF = require("gzreader_moodface")
check(MF.grey("#ffffff") == 255 and MF.grey("#000000") == 0 and MF.grey("#363a8a") == 66, "a web colour as a grey of its lightness")
local light = {}
for i, v in ipairs(MF.VALENCES) do light[i] = MF.greys(v).fill end
check(light[1] < light[2] and light[2] < light[3] and light[3] < light[4] and light[7] < light[6],
    "neighbouring steps differ in lightness (darkest at the ends, as the web's colours)")
local c1, m1 = MF.mouth("very-unpleasant")
local c7, m7 = MF.mouth("very-pleasant")
local c4, m4 = MF.mouth("neutral")
check(m1 < c1 and m7 > c7 and c4 == m4, "the mouth: a frown, a smile, straight in the middle")
check(MF.pixel(20, 20, "neutral") ~= nil and MF.pixel(1, 1, "neutral") == nil and MF.pixel(14, 18, "neutral") == MF.greys("neutral").ink,
    "a round face; its eyes in ink")
check(MF.pixel(20, 32, "neutral", nil, true) > MF.pixel(20, 32, "neutral"), "a face not chosen yet: faded")
local painted = 0
MF.paint({ setPixel = function() painted = painted + 1 end }, 0, 0, 20, "pleasant")
check(painted > 200 and painted < 400, "painted pixel by pixel, the round part only (" .. painted .. " of 400)")
do
    -- a colour screen: the web's own colours
    local ch = MF.channels("very-unpleasant")
    check(ch.r.fill == 0x36 and ch.g.fill == 0x3a and ch.b.fill == 0x8a and ch.r.ink == 255, "a step's colours as channels (fill, light, edge, ink)")
    local r, g, b = MF.rgbPixel(14, 18, "pleasant")
    check(r == 0x3d and g == 0x20 and b == 0, "an eye in the step's ink colour")
    local fr, fg, fb = MF.rgbPixel(20, 34, "pleasant")
    local gr = MF.pixel(20, 34, "pleasant")
    check(fr > fb and math.abs((0.299 * fr + 0.587 * fg + 0.114 * fb) - gr) < 3 and MF.rgbPixel(1, 1, "pleasant") == nil,
        "the fill in orange, as light as its grey; nothing outside the face")
    local BB = require("ffi/blitbuffer")
    local Colour = require("gzreader_colour")
    local was = Colour.enabled
    check(MF.colour() == false and MF.fillColor("neutral") == MF.greys("neutral").fill, "a grey screen: greys, as before")
    BB.ColorRGB32 = function(r2, g2, b2, a) return { r = r2, g = g2, b = b2, a = a } end
    Colour.enabled = function() return true end
    local got, kinds = 0, 0
    MF.paint({ setPixel = function(_s, _x, _y, c) got = got + 1; if type(c) == "table" and c.a == 0xFF then kinds = kinds + 1 end end }, 0, 0, 20, "pleasant")
    local fc = MF.fillColor("very-pleasant")
    check(got == painted and kinds == got and fc.r == 0xd9 and fc.g == 0x62 and fc.b == 0x1c,
        "a colour screen: the face painted in colour (the same pixels), the slider's steps in their colours")
    Colour.enabled = was
    BB.ColorRGB32 = nil
    local src = io.open(PLUGIN .. "/gzreader_journalscreen.lua"):read("*a")
    check(src:find("MoodFace.fillColor(Journal.VALENCES[i])", 1, true) and src:find("bb.paintRoundedRectRGB32", 1, true)
        and not src:find("Color8(MoodFace.greys", 1, true), "the mood slider's track and thumb use them (the RGB painters on colour)")
end

print("== the pick-many windows (feelings, causes, activities): a tap redraws its own button only")
do
    local src = io.open(PLUGIN .. "/gzreader_journalscreen.lua"):read("*a")
    -- (the screen's module needs KOReader's widgets: the two functions are cut out and run)
    local a1 = src:find("function JournalScreen.pickLabel(label, on)", 1, true)
    local a2 = src:find("--- Pick any of `items`", 1, true)
    local dirty = {}
    local JS = {}
    local env = setmetatable({ JournalScreen = JS, UIManager = { setDirty = function(_s, w, fn) dirty[#dirty + 1] = { w, fn } end } }, { __index = _G })
    local fn = a1 and a2 and load(src:sub(a1, a2 - 1), "pick", "t", env)
    if fn then fn() end
    check(JS.pickLabel and JS.pickLabel("Content", true) == "\u{2713} Content" and JS.pickLabel("Content", false) == "Content", "a chosen word has its ✓, another doesn't")
    local set = {}
    local btn = { width = 200, dimen = { x = 10, y = 20, w = 200, h = 40 }, setText = function(b, text, width) set[#set + 1] = { text, width }; b.text = text end }
    local dialog = { getButtonById = function(_s, id) return id == "gz_pick_2" and btn or nil end }
    check(JS.pickRedraw and JS.pickRedraw(dialog, "gz_pick_2", "\u{2713} Content") == true and set[1][1] == "\u{2713} Content" and set[1][2] == 200,
        "a tap: the tapped button's text is changed in place (its width kept)")
    local mode, area
    if dirty[1] then mode, area = dirty[1][2]() end
    check(#dirty == 1 and dirty[1][1] == dialog and mode == "ui" and area == btn.dimen, "…and only that button's part of the screen is refreshed")
    check(JS.pickRedraw(dialog, "gz_pick_9", "x") == false and JS.pickRedraw(nil, "gz_pick_2", "x") == false and #dirty == 1,
        "a button that can't be found: said so (the window is shown again, as before)")
    check(src:find('if not JournalScreen.pickRedraw(dialog, bid, JournalScreen.pickLabel(it.label, has(it.id))) then', 1, true)
        and src:find('row[#row + 1] = { id = bid, text = JournalScreen.pickLabel(it.label, has(it.id)), callback = function()', 1, true),
        "the windows' choices do that, each button with its own id")
end

print("== touch Kindles: the entry in a window; writing and drawing each on the whole screen (the owner, 2026-12-01)")
do
    local src = io.open(PLUGIN .. "/gzreader_journalscreen.lua"):read("*a")
    local function cut(from, to)
        local a, b = src:find(from, 1, true), src:find(to, 1, true)
        return a and b and src:sub(a, b - 1) or nil
    end
    -- the two painters and the area check: cut out and run (the screen's module needs KOReader's widgets)
    local JS = {}
    local painted = {}
    local fake_bb = { paintRect = function(_s, x, y, w, h, c) painted[#painted + 1] = { x, y, w, h, c } end }
    local colour_on = false
    package.loaded["gzreader_colour"] = { enabled = function() return colour_on end }
    local env = setmetatable({ JournalScreen = JS, S = function(px) return px end,
        Blitbuffer = { COLOR_LIGHT_GRAY = "light", gray = function(v) return "gray" .. v end,
            ColorRGB32 = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end } }, { __index = _G })
    local code = cut("function JournalScreen.paintRules(input, bb, x, y)", "--- The entry's drawing as small pictures")
    local fn = code and load(code, "rules", "t", env)
    if fn then fn() end
    local input = { width = 300, height = 100, _gz_margin = 40,
        text_widget = { text_widget = { line_height_px = 30, dimen = { x = 100, y = 10 }, width = 300 } } }
    local n = JS.paintRules and JS.paintRules(input, fake_bb, 100, 10)
    check(n == 3 and painted[1][1] == 60 and painted[1][3] == 340 and painted[1][2] == 39 and painted[3][2] == 99,
        "the words' page: each line runs across the margin too, as on paper (from x " .. tostring(painted[1] and painted[1][1]) .. ")")
    painted = {}
    input._gz_margin = nil
    JS.paintRules(input, fake_bb, 100, 10)
    check(painted[1][1] == 100 and painted[1][3] == 300, "…a box with no margin: the lines under the words only")
    painted = {}
    local rgb = {}
    fake_bb.paintRectRGB32 = function(_s, x, y, w, h, c) rgb[#rgb + 1] = { x, y, w, h, c } end
    JS.paintMargin(fake_bb, 50, 10, 400)
    colour_on = true
    JS.paintMargin(fake_bb, 50, 10, 400)
    check(#painted == 1 and painted[1][1] == 50 and painted[1][4] == 400 and painted[1][5] == "gray0.45"
        and #rgb == 1 and rgb[1][5].r == 0xD9 and rgb[1][5].g == 0x6B,
        "the margin's rule: grey on a grey screen, red on a colour one (as wide-ruled paper's)")
    package.loaded["gzreader_colour"] = nil
    local area = cut("function JournalScreen.sameArea(a, b)", "function JournalScreen:onCloseWidget()")
    local fa = area and load(area, "area", "t", env)
    if fa then fa() end
    local g = function(x, y, w, h) return { x = x, y = y, w = w, h = h } end
    check(JS.sameArea and JS.sameArea(g(1, 2, 3, 4), g(1, 2, 3, 4)) and not JS.sameArea(g(1, 2, 3, 4), g(1, 2, 3, 5))
        and JS.sameArea(false, false) and not JS.sameArea(false, g(1, 2, 3, 4)) and not JS.sameArea(g(1, 2, 3, 4), false),
        "the window in the same place: only it drawn again; moved, grown, or to or from the whole screen: what's behind it too")
    check(src:find('if JournalScreen.sameArea(was, now) then UIManager:setDirty(self, "ui") else UIManager:setDirty("all", "ui") end', 1, true) ~= nil,
        "…as the entry's rebuilt")
    -- how the screen's laid out (each part's run in the emulator: emulator/journal_writing.lua)
    check(src:find('JournalScreen.PAPER = "ruled-wide-margin"', 1, true) ~= nil, "a journal entry's drawing begins on wide-ruled paper with a margin")
    check(src:find('if self.inline and self.drawing then return self:buildDrawing(sw, sh, margin, inner) end\n'
        .. '    if self.inline and self.page == "write" then return self:buildWritePage(sw, sh, margin, inner) end\n'
        .. '    if self.inline then return self:buildWindow(sw, sh) end', 1, true) ~= nil
        and not src:find("buildWeb", 1, true),
        "touch Kindles: the drawing, else the words' own page, else the window (no box for the words in it)")
    check(src:find('local write = self:button("write", written ~= "" and _("Go on writing") or _("Write about it"), half,', 1, true) ~= nil
        and src:find('local draw = self:button("draw", self:sheetCount() > 0 and _("Go on drawing") or _("Draw about it"), half,', 1, true) ~= nil
        and src:find('local cancel = self:button("close", _("Cancel"), S(120), function() self:onClose() end, false, 16)', 1, true) ~= nil
        and src:find('local save = self:button("save", _("Save"), S(120), function() self:save() end, false, 16)', 1, true) ~= nil,
        "the window's foot: Write about it and Draw about it (Go on … once begun), then Cancel and Save")
    check(src:find("self.covers_fullscreen = false\n    self.dimen = self:windowArea()", 1, true) ~= nil
        and src:find("bb:paintRect(win.x + S(6), win.y + S(7), win.w, win.h, Blitbuffer.gray(0.30))", 1, true) ~= nil
        and src:find("bb:paintRect(win.x + math.floor((win.w - tw) / 2), win.y - math.floor(th / 2), tw, th, Blitbuffer.gray(0.22))", 1, true) ~= nil,
        "…a window over what's behind it, with the paper window's shadow and strip of tape")
    check(src:find("if ges.pos:intersectWith(self:windowArea()) then return false end\n    self:onClose()", 1, true) ~= nil
        and src:find("if UIManager:getTopmostVisibleWidget() ~= self then return false end", 1, true) ~= nil,
        "…a tap outside it is Cancel (asking first when something's chosen); not while a window of its own is over it")
    check(src:find("if not scrolls then\n            -- (room for the scrollbar: laid out again, narrower)\n            if col.free then pcall(col.free, col) end\n            return self:buildWindow(sw, sh, true)", 1, true) ~= nil,
        "…too tall for the screen: what's in it scrolls, laid out a scrollbar narrower")
    check(src:find('self.page = "write"\n    self:rebuild("write")\n    UIManager:nextTick(function()\n        if self.page == "write" and self.input and self:isShown() and not self.drawing then self.input:onShowKeyboard() end', 1, true) ~= nil
        and src:find('or self:button("back", "\\u{2190}", left_w, function() self:backToWindow() end, false, 20)', 1, true) ~= nil
        and src:find('if self.page then self:backToWindow(); return true end', 1, true) ~= nil,
        "Write about it: the words' own page with the keyboard up; ← (or Back) to the window")
    check(src:find("self:writingBox(inner - 2 * S(4), math.max(S(JournalScreen.MIN_BOX), sh - used - kb_h - S(18)), true)", 1, true) ~= nil
        and src:find("local margin_w = ruled and S(44) or 0", 1, true) ~= nil,
        "…the words down to the keyboard (or the screen's foot), with a margin")
    check(src:find("local rect = Geom:new{ x = 0, y = 0, w = sw, h = sh }\n    self.drawing_box = rect", 1, true) ~= nil
        and src:find('if after == "typing" then self.page = "write" end -- (Aa: the words\' own page)', 1, true) ~= nil,
        "Draw about it: the drawing screen on the whole screen; its Aa goes to the words' page")
end

print("== a prompt answered with a drawing; place and weather (the owner, 2026-11-19)")
do
    local base = with{ prompt = "What are you grateful for right now?", body = "", goals = {},
        mind = { valence = "neutral", feelings = {}, impacts = {} }, mindKind = "today", activities = {} }
    local plain = Journal.compose(base)
    base.drawn = true
    local drawn = Journal.compose(base)
    check(not plain:find("> What are you grateful", 1, true) and drawn:find("> What are you grateful for right now?\n\n#mood/neutral", 1, true) == 1,
        "no words: no prompt (as the web); a drawing for an answer: the prompt kept … " .. show(drawn))
    local s = Journal.settings({ addLocation = false, addWeather = true, defaultCity = "Boston, MA", temperatureUnit = "celsius",
        showPrompt = true })
    local d = Journal.settings(nil)
    check(s.addLocation == false and s.addWeather == true and s.defaultCity == "Boston, MA" and s.temperatureUnit == "celsius"
        and d.addLocation == true and d.addWeather == true and d.defaultCity == "" and d.temperatureUnit == "fahrenheit"
        and Journal.settings({ temperatureUnit = "kelvin", defaultCity = 5 }).temperatureUnit == "fahrenheit",
        "settings: add location, add weather, default city, temperature unit (the fork's), kept only when of the right kind")
    local st = { valence = "pleasant", feelings = {}, impacts = {}, activities = {}, goals = {}, body = "Dinner at the deli.",
        prompt = "What are you grateful for right now?", weather = { temperature = 56, unit = "fahrenheit", kind = "clear" } }
    local e = Journal.entry(st, Journal.settings({ showPrompt = true }), os.time())
    check(e == "> What are you grateful for right now?\n\nDinner at the deli.\n\n#mood/pleasant #mood/today #weather/clear/56f\n",
        "the weather a tag after the rest, as the web writes it (no weather line since 2026-12-04) … " .. show(e))
    local off = Journal.entry(st, Journal.settings({ addWeather = false }), os.time())
    check(not off:find("56", 1, true), "weather turned off in the journal settings: no line")
end

print("== place and weather (gzreader_journalplace.lua: the fork's weather.ts)")
package.preload["gzreader_log"] = function() return { info = function() end, warn = function() end } end
local Place = require("gzreader_journalplace")
local kinds = {}
for _i, c in ipairs({ 0, 1, 2, 3, 45, 53, 63, 81, 73, 86, 95, 99, 4 }) do kinds[#kinds + 1] = Place.weatherKind(c) end
check(table.concat(kinds, ",") == "clear,mostly-clear,partly-cloudy,cloudy,fog,drizzle,rain,rain,snow,snow,thunderstorm,thunderstorm,cloudy",
    "WMO codes as the fork reads them: " .. table.concat(kinds, ","))
check(Place.weatherLine({ temperature = 56, unit = "fahrenheit", kind = "clear" }) == "56\u{00B0}F, clear"
    and Place.weatherLine({ temperature = -3, unit = "celsius", kind = "partly-cloudy" }) == "-3\u{00B0}C, partly cloudy"
    and Place.weatherLine(nil) == nil, "the weather line: 56°F, clear; -3°C, partly cloudy")
local at = 1795014000 -- 2026-11-18 15:00 UTC
local u = Place.weatherUrl(42.36, -71.06, at, "fahrenheit", at + 3600)
local old = Place.weatherUrl(42.36, -71.06, at - 100 * 86400, "celsius", at)
check(u:find("^https://api%.open%-meteo%.com/v1/forecast%?") ~= nil and u:find("start_date=2026-11-18", 1, true) and u:find("latitude=42.3600", 1, true)
    and u:find("temperature_unit=fahrenheit", 1, true) and u:find("timezone=GMT", 1, true)
    and old:find("^https://archive%-api%.open%-meteo%.com/v1/archive%?") ~= nil and old:find("temperature_unit=celsius", 1, true),
    "Open-Meteo: the forecast for the last three months, the archive before; the day, the place, the unit")
local times, temps, codes = {}, {}, {}
for h = 0, 23 do times[h + 1] = "2026-11-18T" .. string.format("%02d", h) .. ":00"; temps[h + 1] = 40 + h; codes[h + 1] = h == 15 and 0 or 3 end
local w = Place.parseWeather({ hourly = { time = times, temperature_2m = temps, weather_code = codes } }, at, "fahrenheit")
check(w and w.temperature == 55 and w.kind == "clear" and w.unit == "fahrenheit", "the entry's hour picked out of the day (15:00 UTC: 55, clear)")
check(Place.parseWeather({ hourly = { time = times, temperature_2m = {}, weather_code = codes } }, at) == nil
    and Place.parseWeather({}, at) == nil and Place.parseWeather(nil, at) == nil, "no weather in the answer: none")
local cu = Place.cityUrl("Springfield, IL")
local city = Place.parseCity({ results = {
    { latitude = 42.1, longitude = -72.5, name = "Springfield", admin1 = "Massachusetts", admin1_code = "MA", country_code = "US" },
    { latitude = 39.8, longitude = -89.6, name = "Springfield", admin1 = "Illinois", admin1_code = "IL", country_code = "US" } } }, "Springfield, IL")
local first = Place.parseCity({ results = { { latitude = 1, longitude = 2, name = "A" } } }, "A")
check(cu:find("name=Springfield$") ~= nil and not cu:find("IL", 1, true) and city and city.lat == 39.8 and first and first.lat == 1
    and Place.cityUrl("  ") == nil, "the default city: its name asked, the state or country after the comma picks among the answers")
local found = Place.parseSearch({ { lat = "42.31", lon = "-71.11", name = "", display_name = "Jamaica Pond, Boston, MA" } }, "pond")
check(found and found.lat == 42.31 and found.name == "Jamaica Pond" and Place.parseSearch({}, "x") == nil
    and Place.searchUrl("Jason's Deli"):find("q=Jason%27s%20Deli", 1, true) ~= nil,
    "a place by name (OpenStreetMap): its point and a short name")
check(Place.parseReverse({ name = "", address = { suburb = "Jamaica Plain", city = "Boston" } }) == "Jamaica Plain"
    and Place.parseReverse({ name = "Fenway Park" }) == "Fenway Park" and Place.parseReverse({ address = {} }) == nil,
    "a point's short name: its own, else the park, neighbourhood, suburb, city")
check(Place.isoTime("2026-11-18T15:00:00Z") == at and Place.isoTime("2026-11-18T10:00:00-05:00") == at
    and Place.isoTime("2026-11-18T15:00:00.123Z") == at and Place.isoTime("x") == nil, "ISO times (UTC, with an offset) as seconds")
local visits = { { name = "Home", start = "2026-11-18T14:00:00Z", ["end"] = "2026-11-18T16:00:00Z", lat = 1.5, lon = 2.5 } }
local points = { { lat = 3, lon = 4, time = "2026-11-18T14:50:00Z" }, { lat = 5, lon = 6, time = "2026-11-18T15:04:00Z" } }
local pv, pp = Place.placeAt(visits, points, at), Place.placeAt({}, points, at)
check(pv and pv.name == "Home" and pv.lat == 1.5 and pp and pp.lat == 5 and pp.name == nil and Place.placeAt(nil, nil, at) == nil,
    "Dawarich: the visit covering the moment, else the nearest point (the fork's placeAt)")
check(Place.range(at) == "end=2026-11-18T15%3A30%3A00Z&start=2026-11-18T14%3A30%3A00Z", "Dawarich: half an hour either side")
local src = io.open(PLUGIN .. "/gzreader_journalplace.lua"):read("*a")
check(select(2, src:gsub("log_url = shown", "")) == 1 and src:find("local function base(url)", 1, true) ~= nil
    and not src:find("Log.info(.-place%.name") and not src:find("Log.info(.-lat"),
    "privacy: the addresses asked are logged without their query (no place, no coordinates in the log)")

print("== the state of mind panel (the fork's journalState, JournalStatePanel)")
local State = require("gzreader_journalstate")
local mind = State.of({ "Mood/Pleasant", "mood/today", "felt/grateful", "felt/calm", "felt/grateful", "felt/nope", "impact/self-care",
    "impact/nope", "did/reading", "did/Walk", "did/a/b", "trip" }, Journal.defaults())
local function idsOf(list) local o = {} for i, it in ipairs(list) do o[i] = it.id end return table.concat(o, " ") end
check(mind and mind.valence == "pleasant" and mind.kind == "today" and mind.mood_tag == "Mood/Pleasant",
    "its mood: the step, the kind (a day's when none), the tag that records it (as written, to filter by)")
check(idsOf(mind.feelings) == "grateful calm" and mind.feelings[1].label == "Grateful" and mind.feelings[1].tag == "felt/grateful",
    "feelings: the fork's words only, each once, in the note's order")
check(idsOf(mind.impacts) == "self-care nope" and mind.impacts[1].icon == "bath" and mind.impacts[1].label == "Self care"
    and mind.impacts[2].label == "nope" and mind.impacts[2].icon == "sparkles",
    "because of: the fork's causes with their icons, and one of your own (by its tag when it isn't in your list)")
check(idsOf(mind.activities) == "reading walk" and mind.activities[1].icon == "book-open" and mind.activities[1].label == "Reading"
    and mind.activities[2].icon == "star" and mind.activities[2].label == "Walk" and mind.activities[2].tag == "did/Walk",
    "did: any one-segment activity; the settings' label and icon, else its words and a star")
check(State.isShown(mind, "mood/pleasant") and State.isShown(mind, "MOOD/TODAY") and State.isShown(mind, "felt/calm")
    and State.isShown(mind, "did/walk") and not State.isShown(mind, "felt/nope") and State.isShown(mind, "impact/nope")
    and not State.isShown(mind, "did/a/b") and not State.isShown(mind, "trip") and not State.isShown(nil, "felt/calm"),
    "the tags it draws are left out of the note's tag line; the rest (unknown words, deeper tags, other tags) stay")
local now = State.of({ "mood/good", "mood/now" }, Journal.defaults())
check(now and now.valence == "pleasant" and now.kind == "now" and now.mood_tag == "mood/good" and State.isShown(now, "mood/now"),
    "an old face (#mood/good) and a check-in's #mood/now")
check(State.of({ "trip", "mood/today" }, Journal.defaults()) == nil and State.of({}, nil) == nil and State.of(nil, nil) == nil,
    "no panel for a note without journal tags (a lone #mood/today is no mood)")
local own = State.of({ "feel/happy", "why/work", "done/gym" }, Journal.settings({ feelingTagPrefix = "Feel", impactTagPrefix = "why/",
    activityTagPrefix = "done", activities = { { id = "Gym", label = "The gym", icon = "dumbbell" } } }))
check(own and own.valence == nil and idsOf(own.feelings) == "happy" and idsOf(own.impacts) == "work"
    and own.activities[1].label == "The gym" and own.activities[1].icon == "dumbbell",
    "the user's own prefixes and activities (Memos' journal settings)")
local gw = State.of({ "goals/read-20-pages", "Goals/Stretch", "goals/a/b", "weather/partly-cloudy/-4c", "weather/rain/50f", "weather/sleet/3c",
    "impact/night-shifts" }, Journal.settings({ goals = { "Read 20 pages", "Walk" }, impacts = { { id = "night-shifts", label = "Night shifts" } } }))
check(gw and gw.valence == nil and idsOf(gw.goals) == "read-20-pages stretch" and gw.goals[1].label == "Read 20 pages" and gw.goals[2].label == "stretch"
    and gw.goals[2].tag == "Goals/Stretch",
    "goals met (the fork, 2026-12-04): each as you wrote it in your goals, one since renamed by its tag")
check(gw.weather and gw.weather.kind == "partly-cloudy" and gw.weather.temperature == -4 and gw.weather.unit == "celsius"
    and gw.weather.text == "-4\u{00B0}C, partly cloudy" and gw.weather.tag == "weather/partly-cloudy/-4c"
    and State.isShown(gw, "weather/partly-cloudy/-4c") and not State.isShown(gw, "weather/rain/50f") and not State.isShown(gw, "weather/sleet/3c"),
    "the weather: the first tag that's a sky and a temperature, as the weather line reads (the rest stay tags)")
check(gw.impacts[1].label == "Night shifts" and State.isShown(gw, "goals/read-20-pages") and not State.isShown(gw, "goals/a/b"),
    "a cause of your own by your name; the goals' tags left out of the tag line")
check(State.of({ "goals/read" }, Journal.settings({ goalTagPrefix = "" })) == nil and State.of({ "weather/clear/40f" }, Journal.settings({ weatherTagPrefix = "" })) == nil,
    "without a goal or weather prefix, those tags are ordinary tags")
local grey, colour = State.steps("pleasant", false), State.steps("pleasant", true)
check(#grey == 7 and grey[1].label == "\u{2212}3" and grey[7].label == "+3" and grey[6].chosen and not grey[5].chosen and grey[6].fill == nil,
    "grey screens: the seven steps carry −3 … +3, the chosen one marked")
check(colour[6].fill == "#f2a44a" and colour[1].fill ~= "#363a8a" and colour[1].fill:match("^#%x%x%x%x%x%x$"),
    "colour screens: the chosen step in the fork's colour, the others lighter")
local function exists(p) local fh = io.open(p, "rb"); if fh then fh:close() end return fh ~= nil end
local missing = {}
for _i, id in ipairs(Journal.IMPACTS) do
    if not exists(PLUGIN .. "/icons/journal/" .. State.IMPACT_ICONS[id] .. ".svg") then missing[#missing + 1] = id end
end
for _i, icon in ipairs(Journal.ACTIVITY_ICONS) do
    if not exists(PLUGIN .. "/icons/journal/" .. icon .. ".svg") then missing[#missing + 1] = icon end
end
for _i, kind in ipairs(Journal.WEATHER_KINDS) do
    if not exists(PLUGIN .. "/icons/journal/" .. State.WEATHER_ICONS[kind] .. ".svg") then missing[#missing + 1] = kind end
end
if not exists(PLUGIN .. "/icons/journal/square-check.svg") then missing[#missing + 1] = "square-check" end
check(#missing == 0, "an icon for every cause, activity icon, sky and goal (" .. table.concat(missing, " ") .. ")")

print(("journal: %d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
