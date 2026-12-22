-- Category Rush on a real hub (gzreader_tablegames.lua, gzreader_tablescreen.lua's
-- "form" and "answers"; the hub's gzhub/tables_categoryrush.py): a letter, a
-- list of categories and a clock, everyone writing at once and unseen.
-- This Kindle joins the hub as Will; Maya plays from outside (her own device
-- token, through the hub's API). The board's Tables tab has the game's card.
-- Will starts a table for two and Maya joins: the hub deals, and Will, who
-- made it, sets it up (a round of 2 minutes, 2 rounds). Both say Ready and
-- round 1 begins: the letter on its tile, the time left, a line a category.
-- Will writes two answers with the keyboard (Next goes on to the line after)
-- and they are with the hub at once, quietly: Maya's device sees nothing of
-- them, and the log has no word of them. Maya writes hers and presses Done.
-- Will is still typing a third when the time runs out: what he typed is kept
-- a few seconds before the end, and the round ends on this Kindle by itself.
-- The answers: the same thing twice scores for neither, one under the wrong
-- letter scores nothing; Will objects to an answer of Maya's (with two at the
-- table that strikes it) and takes it back. Round 2: Done with lines still
-- empty asks first. After it the table says who won and asks to play again.
--   bingo_hub.sh <tree>/koreader <out> [model] category_rush_hub
-- Checks in <out>/category-rush-hub-checks.txt. With GZ_RUSH_COLOUR=1 it also paints the form and the answers as a
-- colour Kindle shows them (<out>/rush-form-colour.png, <out>/rush-answers-colour.png: the emulator's own screen is
-- grey), and checks they painted. The tour takes about four minutes: round 1 runs its two minutes out.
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
local COLOUR = os.getenv("GZ_RUSH_COLOUR") == "1"
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local function HG() return require("gzreader_hubgames") end
local function Tables() return require("gzreader_tablegames") end
local function maya(method, path, body) return HG().raw(HUB, _G.GZ_MAYA_TOKEN, method, path, body) end
local function will(method, path, body) return HG().raw(HUB, plugin().store.hub.token, method, path, body) end
local function desk() return find("tablegame") end
local function target(w, key)
    for _i, t in ipairs(w and w.targets or {}) do if t.key == key then return t end end
end
-- (pressed as its player would: a tap where the screen is touched; with keys, the 5-way put on it and Press)
local function press(w, key)
    local t = target(w, key)
    if not t then return false end
    if w.touch then
        w:onTbTap(nil, { pos = { x = w.dimen.x + t.x + math.floor(t.w / 2), y = w.dimen.y + t.y + math.floor(t.h / 2) } })
    else
        w.focus_key = key
        w:onTbPress()
    end
    return true
end
local function keys(w)
    local out = {}
    for _i, t in ipairs(w and w.targets or {}) do out[#out + 1] = t.key end
    return table.concat(out, " ")
end
local function area(view, kind)
    for _i, a in ipairs(type(view) == "table" and view.areas or {}) do if a.type == kind then return a end end
end
local function says(view)
    local a = area(view, "text")
    return a and tostring(a.t) or ""
end
-- (a button of the dialog on top, by its words)
local function button(d, text)
    for _i, row in ipairs(d and d.buttons or {}) do for _j, b in ipairs(row) do if b.text == text then return b end end end
end
local function mayaActs(E, act, pick)
    local code, data = maya("POST", "/api/v1/games/" .. E.id .. "/table", { act = act, pick = pick })
    return code, type(data) == "table" and data.table or nil
end
local function logged()
    require("gzreader_log").flush()
    local f = io.open(require("gzreader_places").app() .. "/gzreader.log", "rb")
    local text = f and f:read("*a") or ""
    if f then f:close() end
    return text
end
-- (the table as a colour screen shows it: painted onto a colour canvas with colour switched on, then off again)
local function colour(E, w, name)
    if not COLOUR then return end
    local Blitbuffer = require("ffi/blitbuffer")
    local Screen, Colour = require("device").screen, require("gzreader_colour")
    local was = { Screen.isColorEnabled, Screen.isColorScreen, Colour.enabled }
    Screen.isColorEnabled = function() return true end
    Screen.isColorScreen = function() return true end
    Colour.enabled = function() return true end
    local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
    bb:fill(Blitbuffer.COLOR_WHITE)
    local ok, err = pcall(function() w:paintTo(bb, 0, 0) end)
    if ok then bb:writePNG(E.out .. "/" .. name .. ".png") end
    bb:free()
    Screen.isColorEnabled, Screen.isColorScreen, Colour.enabled = was[1], was[2], was[3]
    check(E, ok, "it paints in colour too (" .. name .. ") " .. tostring(err or ""))
    w:redraw()
end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local p = plugin()
    require("gzreader_gameboard").applySetup(p, { gz_paper = true, gz_games = true })
    require("gzreader_daily").fetch = function() return nil, "offline" end
    local ok, err = require("gzreader_hub").connect(p, HUB, CODE_ME)
    local code, data = HG().raw(HUB, "none", "POST", "/api/v1/enrol", { code = CODE_MAYA, name = "Maya's Kindle" })
    _G.GZ_MAYA_TOKEN = type(data) == "table" and data.token
    local who = select(2, HG().raw(HUB, _G.GZ_MAYA_TOKEN or "none", "GET", "/api/v1/people"))
    E.maya = type(who) == "table" and tonumber(who.me)
    check(E, ok == true and code == 201 and E.maya ~= nil, "this Kindle joins the hub as Will; Maya's device joins too " .. tostring(err))
    local GS = require("gzreader_gameboardscreen")
    GS.tab_at = GS.tabOf("categoryrush")
    E.board = GS.show(p)
end, after = 8 })
add({ shot = "rush-1-board" })
add({ fn = function(E)
    local GS = require("gzreader_gameboardscreen")
    local has = false
    for _i, kind in ipairs(GS.inTab(GS.tab_at)) do if kind == "categoryrush" then has = true end end
    check(E, has and GS.gameName("categoryrush") == "Category Rush", "the board's Tables tab has a card for Category Rush")
    Tables().room("categoryrush").start(plugin(), function(room)
        require("gzreader_tablescreen").show(plugin(), { room = room, on_close = function() end })
    end, 2)
end, after = 8 })
add({ shot = "rush-2-lobby" })
add({ fn = function(E)
    local w = desk()
    local v = w and w:view() or {}
    E.id = w and w.room.id
    check(E, w ~= nil and v.state == "lobby" and tostring(v.status):find("Waiting for 1 more to join", 1, true) ~= nil and target(w, "row:1") == nil
        and target(w, "leave") ~= nil and target(w, "rules") ~= nil, "Will's table: its lobby waits for one more, with Rules and Close (" .. tostring(v.status) .. ")")
    local code = maya("POST", "/api/v1/games/" .. E.id .. "/join", { join = true })
    local seen = select(2, maya("GET", "/api/v1/games/" .. E.id .. "/table"))
    check(E, code == 200 and type(seen) == "table" and seen.table.state == "playing" and seen.table.v == 3
        and seen.table.status == "will sets the game up. Press Ready when you are." and area(seen.table, "form").rows[1].act == nil,
        "Maya joins: the hub deals. Her table says Will sets the game up, and has nothing of the setup to press")
end, after = 12 })
add({ shot = "rush-3-setup" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local f = area(v, "form")
    check(E, v.state == "playing" and v.status == "Yours to set up: press a line to change it. Then press Ready." and f and #f.rows == 3
        and f.rows[1].v == "5 minutes" and f.rows[2].v == "6" and f.rows[3].v == "3" and target(w, "row:1") and target(w, "row:2") and target(w, "row:3")
        and target(w, "btn:ready") and target(w, "btn:go") and says(v) == "Not yet: you, Maya",
        "this Kindle heard it by itself: Will's to set up, a line to press for each setting, Ready and Start anyway (" .. keys(w) .. ")")
    if not w.touch then check(E, w.focus_key == "btn:ready", "keys: the 5-way starts on Ready (" .. tostring(w.focus_key) .. ")") end
    press(w, "row:1")
end, after = 5 })
add({ fn = function() press(desk(), "row:1") end, after = 5 })
add({ fn = function() press(desk(), "row:1") end, after = 5 })
add({ fn = function() press(desk(), "row:3") end, after = 5 })
add({ fn = function() press(desk(), "row:3") end, after = 5 })
add({ fn = function() press(desk(), "row:3") end, after = 5 })
add({ fn = function() press(desk(), "row:3") end, after = 5 })
add({ shot = "rush-4-set-up" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local f = area(v, "form")
    check(E, f.rows[1].v == "2 minutes" and f.rows[2].v == "6" and f.rows[3].v == "2" and v.note == "You set 2 rounds.",
        "three presses on the time and four on the rounds: 2 minutes a round, 2 rounds (" .. tostring(f.rows[1].v) .. ", " .. tostring(f.rows[3].v) .. ")")
    press(w, "btn:ready")
end, after = 6 })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    check(E, v.status == "You're ready. Waiting for the others." and target(w, "btn:ready") == nil and target(w, "btn:go") ~= nil and says(v) == "Ready: you · Not yet: Maya",
        "Will is ready: the table waits for Maya, and he could start anyway (" .. says(v) .. ")")
    -- Maya's Ready, from her own device: round 1 begins for both
    local code, hers = mayaActs(E, "ready")
    E.began = os.time()
    local f = hers and area(hers, "form")
    E.letter = f and f.head
    check(E, code == 200 and f and type(f.head) == "string" and #f.rows == 6 and f.left <= 120 and f.left >= 110 and f.rows[1].act == "answer:0",
        "Maya says Ready: round 1 begins with a letter, six categories and two minutes (" .. tostring(E.letter) .. ", " .. tostring(f and f.left) .. "s)")
end, after = 12 })
add({ shot = "rush-5-round" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local f = area(v, "form")
    local rows = 0
    for i = 1, 6 do if target(w, "row:" .. i) then rows = rows + 1 end end
    local left = w:left()
    check(E, f and f.head == E.letter and rows == 6 and target(w, "btn:done") ~= nil and left and left > 90 and left <= 120
        and v.status == "Round 1 of 2. Write something beginning with " .. E.letter .. " for each of the 6.",
        "this Kindle heard it by itself: the letter " .. tostring(E.letter) .. ", a line to press for each category, Done (" .. tostring(left) .. "s left)")
    if not w.touch then check(E, w.focus_key == "row:1", "keys: the 5-way starts on the first line to write, not on Done (" .. tostring(w.focus_key) .. ")") end
    E.cats = {}
    for i, row in ipairs(f.rows) do E.cats[i] = row.t end
    colour(E, w, "rush-form-colour")
    press(w, "row:1")
end, after = 4 })
add({ shot = "rush-6-keyboard" })
add({ fn = function(E)
    local w = desk()
    local d = w.input and w.input.dialog
    check(E, d ~= nil and find("tablegame") == w and d.title == E.cats[1] and d.description == "Something beginning with " .. E.letter .. "."
        and button(d, "Cancel") and button(d, "Keep") and button(d, "Next"), "a line pressed: the keyboard, named for its category, with Keep and Next")
    E.first = E.letter .. "pple pie"
    d:setInputText("  " .. E.first .. "  ")
    button(d, "Next").callback()
end, after = 5 })
add({ fn = function(E)
    local w = desk()
    local d = w.input and w.input.dialog
    local f = area(w:view(), "form")
    check(E, w:typed(f, 1) == E.first and d ~= nil and d.title == E.cats[2], "Next: the first line has what was typed (its spaces trimmed), and the keyboard is on the second")
    E.second = E.letter .. "ntelope"
    d:setInputText(E.second)
    button(d, "Keep").callback()
end, after = 6 })
add({ shot = "rush-7-written" })
add({ fn = function(E)
    local w = desk()
    local f = area(w:view(), "form")
    local mine = select(2, will("GET", "/api/v1/games/" .. E.id .. "/table"))
    local hers = select(2, maya("GET", "/api/v1/games/" .. E.id .. "/table"))
    local events = select(2, maya("GET", "/api/v1/games/" .. E.id .. "/events?after=0"))
    local JSON = require("gzreader_json")
    local seen = JSON.encode(hers) .. JSON.encode(events)
    local mf = type(mine) == "table" and area(mine.table, "form")
    check(E, w.input == nil and w:typed(f, 2) == E.second and mf and mf.rows[1].v == E.first and mf.rows[2].v == E.second and mf.rows[3].v == "",
        "Keep: both lines are on the screen, and the hub has them already")
    check(E, not seen:find("pple pie", 1, true) and not seen:find("ntelope", 1, true), "Maya's device is given nothing of them: not in her table, not in the game's list")
    local log = logged()
    check(E, log:find("tables: game " .. E.id .. " did answer:0 now at", 1, true) ~= nil and log:find("tables: game " .. E.id .. " did answer:1 now at", 1, true) ~= nil
        and not log:find("pple pie", 1, true) and not log:find("ntelope", 1, true), "the log says two lines were written, by their numbers, and no word of what they say")
    if not w.touch then check(E, w.focus_key == "row:3", "keys: the 5-way went on to the next line still empty (" .. tostring(w.focus_key) .. ")") end
    -- Maya writes hers: the first the same thing another way, the second under another letter, the third her own
    local other = E.letter == "Z" and "Y" or "Z"
    mayaActs(E, "answer:0", "the " .. E.letter:lower() .. "PPLE PIE!")
    mayaActs(E, "answer:1", other .. "ebra")
    E.hers = E.letter .. "rmchair"
    mayaActs(E, "answer:2", E.hers)
    local code = mayaActs(E, "done")
    check(E, code == 200, "Maya writes three and presses Done")
end, after = 10 })
add({ shot = "rush-8-maya-done" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    check(E, says(v) == "Done: Maya · Not yet: you" and v.note == "Maya finished writing." and target(w, "row:4") ~= nil,
        "this Kindle heard it by itself: Maya is done, Will isn't yet (" .. says(v) .. ")")
    -- Will is typing a line when the time runs out: it isn't kept by him
    press(w, "row:4")
    E.typing = E.letter .. "rchway"
    if w.input then w.input.dialog:setInputText(E.typing) end
    E.left_then = w:left()
end, after = 4 })
add({ shot = "rush-9-typing" })
-- (the rest of round 1's two minutes: about 40 seconds of them have gone)
add({ fn = function(E)
    local w = desk()
    check(E, w.input ~= nil and E.left_then and E.left_then > 20 and w.tick ~= nil, "the keyboard is open with a line being typed, and the round's clock is running (" .. tostring(E.left_then) .. "s left)")
end, after = 96 })
add({ shot = "rush-10-answers" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = area(v, "answers")
    local elapsed = os.time() - E.began
    check(E, elapsed >= 120 and a ~= nil and w.input == nil and area(v, "form") == nil and v.note == "Time's up." and w.note == "",
        "the time ran out (" .. elapsed .. "s): the keyboard has gone and the answers are shown, with nothing pressed (" .. tostring(v.note) .. " " .. tostring(w.note) .. ")")
    if not a then return end
    local c1, c2, c3, c4 = a.rows[1].cells, a.rows[2].cells, a.rows[3].cells, a.rows[4].cells
    check(E, c4[1].me == true and c4[1].t == E.typing and c4[1].pts == 1, "what Will was typing when the time ran out was kept, and scores (" .. tostring(c4[1].t) .. ")")
    check(E, c1[1].why == "same" and c1[2].why == "same" and c1[1].pts == 0 and c1[2].pts == 0 and c1[2].act == nil,
        "the same thing from both scores for neither, and can't be objected to")
    check(E, c2[1].pts == 1 and c2[2].why == "letter" and c2[2].pts == 0 and c3[1].t == "" and c3[2].pts == 1 and c3[2].act == "object:2:1",
        "an answer under another letter scores nothing; Maya's own scores, and Will can object to it")
    check(E, v.seats[1].text == "2" and v.seats[2].text == "1" and target(w, "btn:ready") ~= nil
        and v.status == "Round 1, the letter " .. E.letter .. ". Press an answer you don't accept. Then press Ready for round 2.", "the scores so far, and Ready for round 2 (" .. tostring(v.status) .. ")")
    local events = select(2, will("GET", "/api/v1/games/" .. E.id .. "/events?after=0"))
    local clock
    for _i, e in ipairs(type(events) == "table" and events.events or {}) do if type(e.body) == "table" and e.body.clock == true then clock = e.body.t end end
    check(E, clock == "Time's up.", "the hub ended the round by its own clock (" .. tostring(clock) .. ")")
    colour(E, w, "rush-answers-colour")
    -- (the answers may be in pages on a small screen: the third category's page)
    local pages = 0
    while not target(w, "obj:3:2") and target(w, "pg:more") and pages < 6 do
        press(w, "pg:more")
        w:paintTo(require("device").screen.bb, 0, 0)
        pages = pages + 1
    end
    E.paged = pages
    check(E, target(w, "obj:3:2") ~= nil, "Maya's answer can be pressed" .. (pages > 0 and " (on page " .. (pages + 1) .. " of the answers: More)" or ""))
    press(w, "obj:3:2")
end, after = 7 })
add({ shot = "rush-11-objected" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = area(v, "answers")
    local cell = a and a.rows[3].cells[2] or {}
    check(E, cell.on == true and cell.n == 1 and cell.why == "struck" and cell.pts == 0 and v.seats[2].text == "0" and v.note == "You objected to an answer.",
        "Will objects: with two at the table that's most of the others, and her answer is struck (" .. tostring(v.note) .. ")")
    check(E, (w.answers_at or 1) == (E.paged or 0) + 1, "the answers stay on the page they were on")
    press(w, "obj:3:2")
end, after = 7 })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local cell = area(v, "answers").rows[3].cells[2]
    check(E, cell.on == false and cell.pts == 1 and cell.why == nil and v.seats[2].text == "1" and v.note == "You took back an objection.", "pressed again: the objection is taken back, and it scores")
    press(w, "btn:ready")
end, after = 6 })
add({ fn = function(E)
    local code, hers = mayaActs(E, "ready")
    local f = hers and area(hers, "form")
    E.letter2 = f and f.head
    check(E, code == 200 and f and f.head ~= E.letter and f.rows[1].t ~= E.cats[1], "both ready: round 2, with another letter and other categories (" .. tostring(E.letter2) .. ")")
end, after = 12 })
add({ shot = "rush-12-round-2" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local f = area(v, "form")
    local empty = true
    for i = 1, 6 do if w:typed(f, i) ~= "" then empty = false end end
    check(E, f and f.head == E.letter2 and empty and v.seats[1].text == "2" and v.seats[2].text == "1" and target(w, "row:1") ~= nil,
        "this Kindle heard it by itself: round 2's form is empty (nothing of round 1 is left on it), the scores carried over")
    press(w, "row:1")
    E.third = E.letter2 .. "ggplant"
    if w.input then
        w.input.dialog:setInputText(E.third)
        button(w.input.dialog, "Keep").callback()
    end
end, after = 6 })
add({ fn = function(E)
    press(desk(), "btn:done")
end, after = 4 })
add({ shot = "rush-13-done-asks" })
add({ fn = function(E)
    local w = desk()
    local d = top()
    check(E, d ~= w and tostring(d.text):find("5 of 6 are still empty.", 1, true) == 1 and tostring(d.text):find("Done anyway?", 1, true) ~= nil,
        "Done with lines still empty asks first (" .. tostring(d and d.text):gsub("\n", " ") .. ")")
    if d ~= w then
        UIM():close(d)
        d.ok_callback()
    end
end, after = 7 })
add({ shot = "rush-14-done" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local f = area(v, "form")
    check(E, v.status == "You're done. Waiting for Maya." and target(w, "row:1") == nil and target(w, "btn:done") == nil and f and f.rows[1].v == E.third,
        "Done: nothing more to write, his answer as the hub has it, waiting for Maya (" .. tostring(v.status) .. ")")
    mayaActs(E, "answer:0", E.letter2 .. "lephant")
    mayaActs(E, "done")
end, after = 12 })
add({ shot = "rush-15-answers-2" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = area(v, "answers")
    check(E, a ~= nil and a.rows[1].cells[1].pts == 1 and a.rows[1].cells[2].pts == 1 and v.seats[1].text == "3" and v.seats[2].text == "2"
        and v.status == "Round 2, the letter " .. E.letter2 .. ". Press an answer you don't accept. Then press Ready to see who won.",
        "both done: round 2's answers, by itself, with Ready to see who won (" .. tostring(v.status) .. ")")
    press(w, "btn:ready")
end, after = 6 })
add({ fn = function(E)
    mayaActs(E, "ready")
end, after = 12 })
add({ shot = "rush-16-over" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local got = select(2, will("GET", "/api/v1/games/" .. E.id))
    local me = select(2, will("GET", "/api/v1/people")).me
    check(E, v.state == "over" and tostring(v.status):find("You won!", 1, true) == 1 and area(v, "answers") ~= nil and target(w, "btn:ready") == nil and target(w, "obj:1:2") == nil
        and type(got) == "table" and got.game.state == "over" and tonumber(got.game.result.winner) == me,
        "after the last round the table says Will won, with the last answers still to read, and so does the hub (" .. tostring(v.status) .. ")")
    local history = plugin().store.games.history or {}
    check(E, history[1] ~= nil and history[1].k == "categoryrush" and history[1].s == "against Maya", "the win is in his board's history")
    local d = top()
    local texts = {}
    for _i, row in ipairs(d and d ~= w and d.buttons or {}) do texts[#texts + 1] = row[1].text end
    for _i, row in ipairs(d and d ~= w and d.rows or {}) do texts[#texts + 1] = tostring(row.label or row.text) end
    local asked = table.concat(texts, " | ")
    check(E, d ~= w and asked:find("Play again", 1, true) ~= nil, "at the end it asks to play again (" .. asked .. ")")
    if d and d ~= w then UIM():close(d) end
end, after = 3 })
add({ shot = "rush-17-end" })
add({ fn = function(E)
    local w = desk()
    local log = logged()
    local game = "tables: game " .. E.id .. " "
    local words = { "pple pie", "ntelope", "rchway", "ggplant", "rmchair", "lephant", "ebra" }
    local leaked
    for _i, word in ipairs(words) do if log:find(word, 1, true) then leaked = word end end
    check(E, log:find("categoryrush table opened (game " .. E.id .. ")", 1, true) ~= nil and not log:find("Maya", 1, true) and leaked == nil
        and log:find(game .. "(categoryrush) is playing at", 1, true) ~= nil and log:find(game .. "(categoryrush) is over at", 1, true) ~= nil
        and log:find(game .. "did done now at", 1, true) ~= nil and log:find(game .. "did object:2:1 now at", 1, true) ~= nil,
        "the log has the table by its game's number and what was pressed, no one's name and no answer (" .. tostring(leaked) .. ")")
    if w then UIM():close(w) end
    local out = io.open(E.out .. "/category-rush-hub-checks.txt", "w")
    if out then out:write(table.concat(checks, "\n") .. "\n"); out:close() end
end, after = 2 })
return s
