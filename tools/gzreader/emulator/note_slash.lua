-- The note editor's keyboard on a touch Kindle (gzreader_hashkey.lua) and
-- Memos' blocks after a "/" (gzreader_richedit.lua's "/" list): the bar's
-- / # ← ↑ ↓ →, the letters' bottom row with , and . right of the space bar;
-- / tapped on an empty line: the blocks in a list under the line with the
-- keyboard still up; "hea" typed narrows it to the headings; one tapped; a
-- "/" followed by words just stays words.
--   GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader run.sh note_slash.lua <out>
-- Checks in <out>/note-slash-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg)
    checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg
    E.say(checks[#checks])
end
local function UIM() return require("ui/uimanager") end
local function keyboard(E) return E.ed.rich_input and E.ed.rich_input.keyboard end
local function row(kb, n)
    local labels = {}
    for _i, k in ipairs(kb.layout[n] or {}) do labels[#labels + 1] = k.label end
    return table.concat(labels, " ")
end
local function find(kb, label)
    for _r, r in ipairs(kb.layout or {}) do
        for _c, k in ipairs(r) do if k.label == label then return k end end
    end
end
-- (a key pressed as a finger would: its callback)
local function press(E, label) local k = find(keyboard(E), label); if k then k.callback() end; return k ~= nil end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    E.ed = require("gzreader_noteeditor").show({ memo = { content = "Packing list", visibility = "PRIVATE" }, on_save = function() end })
end, after = 5 })
add({ fn = function(E)
    local r = E.ed.rich_input
    if r and r.onShowKeyboard then r:onShowKeyboard() end
end, after = 4 })
add({ shot = "note-slash-1-keyboard" })
add({ fn = function(E)
    local kb = keyboard(E)
    check(E, kb ~= nil and row(kb, 1) == "/ # ← ↑ ↓ → ☺", "the bar on top of the keyboard, ☺ at its end: " .. (kb and row(kb, 1) or "no keyboard"))
    local last = kb and row(kb, #kb.layout) or ""
    check(E, last:find("_ , . ⮠", 1, true) ~= nil and not last:find("☺", 1, true), "the bottom row: , and . right of the space bar, no ☺ (" .. last .. ")")
    -- ☺ on the bar: the emoji keys; again: the letters
    find(kb, "☺").callback()
    E.emoji_on = kb.gz_emoji_on and row(kb, 1):find("☺", 1, true) ~= nil
end, after = 3 })
add({ shot = "note-slash-1b-emoji" })
add({ fn = function(E)
    local kb = keyboard(E)
    check(E, E.emoji_on == true, "☺ on the bar: the emoji keys, the bar (and ☺) still on top")
    find(kb, "☺").callback()
    check(E, not kb.gz_emoji_on and find(kb, "q") ~= nil, "☺ again: the letters")
    -- a new line, then / from the bar
    E.ed.rich_input:addChars("\n")
    press(E, "/")
end, after = 3 })
add({ shot = "note-slash-2-list" })
add({ fn = function(E)
    local r = E.ed.rich_input
    local st = r:slash()
    local kb = keyboard(E)
    check(E, st ~= nil and #st.items == 6 and st.items[6].id == "more" and kb and kb:isVisible() and #UIM()._window_stack >= 2 and not UIM()._window_stack[#UIM()._window_stack].widget.buttons,
        "/ on an empty line: the blocks listed under the line, the keyboard still up, no dialog")
    press(E, "h"); press(E, "e"); press(E, "a")
end, after = 3 })
add({ shot = "note-slash-3-narrowed" })
add({ fn = function(E)
    local r = E.ed.rich_input
    local st = r:slash()
    check(E, st and #st.items == 4 and st.items[1].id == "h1", "typing hea: the list narrowed to the four headings")
    -- Heading 2 tapped
    local rect = r:slashRect(st)
    r:onTapEdit(nil, { pos = { x = r.dimen.x + rect.x + 20, y = r.dimen.y + rect.y + rect.pad + rect.row_h + 5 } })
    press(E, "t"); press(E, "o"); press(E, "o"); press(E, "l"); press(E, "s")
    local text = r:getText()
    check(E, text == "Packing list\n\n## tools" and r:slash() == nil, "Heading 2 tapped: the /hea gone, a heading typed into (" .. text:gsub("\n", "⏎") .. ")")
    -- / then words: just words
    r:addChars("\n")
    press(E, "/")
    press(E, "x")
    press(E, "y")
    check(E, r:slash() == nil and r:getText():sub(-3) == "/xy", "/xy matches no block: the list goes, the words stay")
end, after = 3 })
add({ shot = "note-slash-4-typed-on" })
add({ fn = function(E)
    local f = io.open(E.out .. "/note-slash-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
    UIM():close(E.ed)
end, after = 1 })
return s
