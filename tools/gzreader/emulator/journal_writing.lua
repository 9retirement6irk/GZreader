-- A journal entry on a touch Kindle: a window over what's behind it (as the
-- paper and sticker windows are): how you felt, what you did, goals, where and
-- the weather, a prompt with Another, then Write about it / Draw about it, and
-- Cancel / Save. Write about it: the words on a page of their own (the whole
-- screen, wide-ruled lines with a margin, the keyboard up; ← back to the
-- window). Draw about it: the drawing screen on the whole screen, on
-- wide-ruled paper with a margin (its tools, pinch and pan; ← back to the
-- window with a picture of the drawing, Aa to the words, Save saves the entry).
-- A tap outside the window is Cancel (asking first when something's chosen).
--   python3 -I demo/mock_memos.py 18090 --sample --journal &
--   GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader run.sh journal_writing.lua <out>
-- (GZ_EMU_MODEL=scribe too: the pen draws, a finger moves the page.)
-- Checks go to <out>/journal-writing-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function fm() return require("apps/filemanager/filemanager").instance end
local function plugin() return fm() and fm().gzreader end
local MODEL = os.getenv("GZ_EMU_MODEL") or "pw3"
local PEN = MODEL == "scribe"
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local function journal() return find("gz_journal") end
local function screen() return find("gz_drawscreen") end
local function centre(d) return { d.x + math.floor(d.w / 2), d.y + math.floor(d.h / 2) } end
local function tapAt(E, p) if PEN then E.penTap(p) else E.tap(p) end end
local function buttonWhere(pred)
    local d = screen()
    for _i, b in ipairs(d and d.buttons or {}) do
        if pred(b.tool) then return { b.rect.x + d.ox + math.floor(b.rect.w / 2), b.rect.y + d.oy + math.floor(b.rect.h / 2) } end
    end
end
local function button(id) return buttonWhere(function(t) return t.id == id end) end
-- (the page's part of the drawing screen: under its top bar, clear of the tools down the side)
local function area()
    local d = screen()
    local p = d.pane
    return { x = p.x + math.floor(p.w * 0.2), y = p.y + d.top_h + 40, w = math.floor(p.w * 0.6), h = p.h - d.top_h - 80 }
end
local function stroke(E, win, fy)
    local pts = {}
    for i = 0, 10 do pts[#pts + 1] = { win.x + math.floor(win.w * (0.1 + 0.08 * i)), win.y + math.floor(win.h * fy + 15 * math.sin(i)) } end
    if PEN then E.pen(pts, 0.4) else E.finger(pts, 0.4) end
end
local strokes_before
local function sw() return require("device").screen:getWidth() end
local function sh() return require("device").screen:getHeight() end
local function jtap(E, id) local b = journal() and journal().buttons[id]; if b and b.dimen then tapAt(E, centre(b.dimen)) end end

add({ fn = function(_E)
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    local p = plugin()
    p.store.memos = { server = "http://127.0.0.1:18090", token = "memos-test-token", prefix = "/api/v1", user = "Will", queue = {} }
    require("gzreader_notes").journal(p)
end, after = 3 })
add({ shot = "1-window", after = 0.5 })
add({ fn = function(E)
    local j = journal()
    local win = j and j.win
    check(j and win and not j.covers_fullscreen and win.w < sw() and win.h < sh() and win.x > 0 and win.y > 0,
        "a journal entry: a window over what's behind it (" .. (win and (win.w .. "x" .. win.h .. " at " .. win.x .. "," .. win.y) or "none") .. ")")
    check(j.buttons["mood-4"] and j.buttons.write and j.buttons.draw and j.buttons.close and j.buttons.save and j.buttons.prompt,
        "…how you felt, the prompt with Another, Write about it, Draw about it, Cancel, Save")
    check(j.input == nil and E.findText("Write about it") ~= nil and E.findText("Draw about it") ~= nil, "…no box for the words in it")
    local w, d = j.buttons.write.dimen, j.buttons.draw.dimen
    local pr = j.buttons.prompt.dimen
    check(w.y > pr.y and d.y == w.y and d.x > w.x and w.y + w.h <= win.y + win.h, "…Write and Draw side by side under the prompt, inside the window")
    jtap(E, "mood-6")
end, after = 3 })
add({ fn = function(E)
    local j = journal()
    check(j.state.valence == "pleasant" and j.win and not j.covers_fullscreen, "a step chosen: still the window")
    jtap(E, "write")
end, after = 4 })
add({ shot = "2-writing", after = 0.5 })
add({ fn = function(_E)
    local j = journal()
    check(j and j.page == "write" and j.covers_fullscreen and j.win == nil and j.writing and j.input and j.input:isKeyboardVisible(),
        "Write about it: the words' own page, the whole screen, the keyboard up")
    local kb = j.input.keyboard.dimen
    check(j.input.dimen.y + j.input.dimen.h <= kb.y + 2, "…the words above the keyboard")
    check(j.input._gz_margin and j.input._gz_margin > 0 and j.input.dimen.x > j.input._gz_margin, "…a margin at their left (wide-ruled paper)")
    j.input:addChars("Walked to the lake.")
end, after = 1 })
add({ fn = function(E) jtap(E, "done-writing") end, after = 3 })
add({ shot = "3-written", after = 0.5 })
add({ fn = function(E)
    local j = journal()
    check(j and j.page == "write" and not j.writing and not j.input:isKeyboardVisible() and j.state.body == "Walked to the lake.",
        "Done: the keyboard away, still the words' page, the words kept")
    check(j.input.dimen.y + j.input.dimen.h > sh() * 0.8, "…the lines down to the screen's foot")
    jtap(E, "back")
end, after = 4 })
add({ shot = "4-window-again", after = 0.5 })
add({ fn = function(E)
    local j = journal()
    check(j and j.page == nil and j.win and not j.covers_fullscreen and j.state.body == "Walked to the lake.",
        "←: back to the window, the words kept")
    check(E.findText("Go on writing") ~= nil, "…Write about it is now Go on writing")
    jtap(E, "draw")
end, after = 5 })
add({ shot = "5-drawing", after = 0.5 })
add({ fn = function(E)
    local d = screen()
    local p = d and d.pane
    check(d and p and d.journal and p.x == 0 and p.y == 0 and p.w == sw() and p.h == sh(), "Draw about it: the drawing screen on the whole screen")
    check(d and d.sketch:paper() == "ruled-wide-margin", "…on wide-ruled paper with a margin (" .. tostring(d and d.sketch:paper()) .. ")")
    local all = true
    for _i, id in ipairs({ "pen", "eraser", "undo", "paper", "pages", "typing", "cancel" }) do if not button(id) then all = false end end
    check(all, "…its tools, Aa and ←")
    strokes_before = d and #d.sketch:live() or 0
end, after = 1 })
add({ fn = function(E)
    stroke(E, area(), 0.3)
    if PEN then E.penAway(0.6) end
end, after = 3 })
add({ fn = function(E)
    local d = screen()
    check(d and #d.sketch:live() == strokes_before + 1, "drawn")
    tapAt(E, button("cancel"))
end, after = 5 })
add({ shot = "6-window-drawn", after = 0.5 })
add({ fn = function(E)
    local j = journal()
    check(j and screen() == nil and j.win and j:sheetCount() == 1 and j.preview and j.preview.pages == 1,
        "←: back to the window, the drawing kept, a picture of it in the window")
    check(E.findText("Go on drawing") ~= nil, "…Draw about it is now Go on drawing")
    local pv = j.preview.first.dimen
    E.tap(centre(pv))
end, after = 5 })
add({ fn = function(E)
    local d = screen()
    check(d and #d.sketch:live() == strokes_before + 1, "a tap on its picture: the same drawing, to go on with")
    tapAt(E, button("typing"))
end, after = 5 })
add({ fn = function(E)
    local j = journal()
    check(j and screen() == nil and j.page == "write" and j.writing and j.input:isKeyboardVisible(), "Aa: the words' page, the keyboard up")
    j.input:addChars(" Then home.")
    E.tap(centre(j.draw_chip.dimen))
end, after = 5 })
add({ fn = function(E)
    local d = screen()
    check(d and d.pane.y == 0 and #d.sketch:live() == strokes_before + 1, "✎ on the words' page: the drawing again, the whole screen")
    tapAt(E, button("done"))
end, after = 5 })
add({ fn = function(E)
    local q = plugin().store.memos.queue or {}
    local last = q[#q]
    local queued = last and last.op == "create" and last.content:find("Walked to the lake. Then home.", 1, true) and last.drawings and #last.drawings == 1
    local h = io.popen("curl -s http://127.0.0.1:18090/__state")
    local st = require("json").decode(h:read("*a") or "{}") or {}
    h:close()
    local sent = false
    for _i, m in ipairs(st.memos or {}) do
        if tostring(m.content):find("Walked to the lake. Then home.", 1, true) and #(m.attachments or {}) == 1 then sent = true end
    end
    check(journal() == nil and (queued or sent), "the drawing screen's Save: the entry saved, its words and its drawing together (" .. (sent and "in Memos" or "queued") .. ")")
    require("gzreader_notes").journal(plugin())
end, after = 3 })
-- a tap outside the window: an empty entry closes; one with something chosen asks
add({ fn = function(E) E.tap({ 10, 10 }) end, after = 3 })
add({ fn = function(E)
    check(journal() == nil, "a tap outside an empty entry's window: closed")
    require("gzreader_notes").journal(plugin())
end, after = 3 })
add({ fn = function(E) jtap(E, "mood-2") end, after = 3 })
add({ fn = function(E) E.tap({ 10, sh() - 10 }) end, after = 3 })
add({ shot = "7-asks", after = 0.5 })
add({ fn = function(E)
    check(journal() ~= nil and E.findText("Save this journal entry?") ~= nil, "…with a step chosen: Save, Discard or Keep going")
    E.tap("Discard")
end, after = 3 })
add({ fn = function(E)
    check(journal() == nil, "Discard: closed")
    local f = io.open(E.out .. "/journal-writing-checks.txt", "w")
    f:write(table.concat(lines, "\n") .. "\n")
    f:close()
end, after = 1 })

return s
