-- The quick panel's Calculator (gzreader_calcwindow.lua): added among your tiles, opened from the
-- panel as a window over Home, a sum typed (taps on a touch Kindle, letter keys on one with a
-- keyboard, the 5-way and Press on a Kindle 4), dividing by 0, closed (a tap outside it, or Back)
-- and opened again as it was left.
--   GZ_EMU_MODEL=k3|k4|kt|pw3|scribe GZ_EMU_TREE=<tree>/koreader ./run.sh calculator.lua <out>
-- GZ_EMU_COLOUR=1: colour switched on, each shot also painted in colour (<name>-colour.png).
-- Checks in <out>/calculator-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local COLOUR = os.getenv("GZ_EMU_COLOUR") == "1"
local TOUCH = { kt = true, pw3 = true, scribe = true, nst = true, nook = true }
local KEYBOARD = { k2 = true, k3 = true, dx = true, dxg = true }
local function CW() return require("gzreader_calcwindow") end
local function view() return require("gzreader_calculator").view(CW().state) end

local function shot(name)
    add({ shot = name })
    if COLOUR then
        add({ fn = function(E)
            local Blitbuffer = require("ffi/blitbuffer")
            local Screen = require("device").screen
            local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
            bb:fill(Blitbuffer.COLOR_WHITE)
            for _i, w in ipairs(UIM()._window_stack) do
                if w.widget.name == "gzreader calculator" then w.widget:paintTo(bb, 0, 0) end
            end
            bb:writePNG(E.out .. "/" .. name .. "-colour.png")
            bb:free()
        end, after = 1 })
    end
end

-- a calculator key as this Kindle presses it: a tap on it, its letter, or the 5-way to it and Press
local LETTER = { ["1"] = "Q", ["2"] = "W", ["3"] = "E", ["4"] = "R", ["5"] = "T", ["6"] = "Y", ["7"] = "U", ["8"] = "I", ["9"] = "O",
    ["0"] = "P", ["+"] = "A", ["-"] = "S", ["*"] = "X", ["/"] = "D", ["%"] = "H", neg = "N", C = "C", back = "Del", ["."] = "Period",
    ["="] = "Enter" }
local function find(key)
    local w = CW().open
    for r, row in ipairs(w and w.layout or {}) do
        for c, k in ipairs(row) do if k.spec.key == key then return r, c, k end end
    end
end
local function press(key)
    add({ fn = function(E)
        local r, c, k = find(key)
        if not k then return E.say("no key " .. key) end
        if TOUCH[E.model] then
            E.tap({ k.dimen.x + math.floor(k.dimen.w / 2), k.dimen.y + math.floor(k.dimen.h / 2) })
        elseif KEYBOARD[E.model] then
            E.key(LETTER[key])
        else
            -- (the Kindle 4: the ring moved to the key, then Press)
            local w = CW().open
            local dy, dx = r - w.selected.y, c - w.selected.x
            for _i = 1, math.abs(dy) do E.key(dy > 0 and "Down" or "Up") end
            for _i = 1, math.abs(dx) do E.key(dx > 0 and "Right" or "Left") end
            E.key("Press")
        end
    end, after = 1.5 })
end
local function keys(list) for _i, k in ipairs(list) do press(k) end end

--- The quick panel, and its Calculator tile picked (a tap, its letter, or on a Kindle 4 by its callback).
local function openFromPanel(name)
    add({ fn = function() require("gzreader_panel").show(plugin()) end, after = 4 })
    if name then add({ shot = name }) end
    add({ fn = function(E)
        local P = require("gzreader_panel")
        local tile
        for _i, p in ipairs(P.open and P.open.placed or {}) do
            if p.tile.label == "Calculator" then tile = p.tile end
        end
        check(E, tile ~= nil and tile.icon == "calculator", "the quick panel: Calculator among your tiles, with its icon")
        if not tile then return end
        if TOUCH[E.model] then
            E.tap({ tile.dimen.x + math.floor(tile.dimen.w / 2), tile.dimen.y + math.floor(tile.dimen.h / 2) })
        elseif KEYBOARD[E.model] and tile.key_letter then
            E.key(tile.key_letter)
        else
            tile.callback()
        end
    end, after = 5 })
end

-- past the setup guide, to Home; Calculator added among your tiles (Settings → Home and tabs →
-- Quick panel → Your tiles → Add a GZreader page)
add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    if COLOUR then
        local Screen = require("device").screen
        Screen.isColorEnabled = function() return true end
        Screen.isColorScreen = function() return true end
        require("device").hasColorScreen = function() return true end
        require("gzreader_colour").enabled = function() return true end
    end
    local Custom = require("gzreader_panelcustom")
    local offered = false
    for _i, c in ipairs(Custom.pageChoices()) do
        if c.page == "calculator" then offered = true; Custom.add(c) end
    end
    check(E, offered, "Add a GZreader page offers the Calculator")
end, after = 8 })
openFromPanel("calc-0-panel")
add({ fn = function(E)
    local w = CW().open
    check(E, w ~= nil and w.covers_fullscreen == false, "the tile opens the calculator, a window over Home")
    check(E, view().shown == "0", "…showing 0")
end, after = 1 })
shot("calc-1-open")
-- 12 + 7 × 3 = 33 (× before +)
keys({ "1", "2", "+", "7", "*", "3" })
add({ fn = function(E)
    local v = view()
    check(E, v.shown == "3" and v.line == "12 + 7 \u{00D7}", "typing: the sum so far above the number (" .. tostring(v.line) .. " / " .. tostring(v.shown) .. ")")
end, after = 1 })
shot("calc-2-typing")
press("=")
add({ fn = function(E)
    local v = view()
    check(E, v.shown == "33" and v.line == "12 + 7 \u{00D7} 3 =", "= works it out: 33 (" .. tostring(v.shown) .. ")")
end, after = 1 })
shot("calc-3-answer")
-- ÷ 0 =
keys({ "/", "0", "=" })
add({ fn = function(E)
    check(E, view().err == "zero", "dividing by 0: an error")
end, after = 1 })
shot("calc-4-error")
-- C, 50 %, then closed
keys({ "C", "5", "0", "%" })
add({ fn = function(E)
    check(E, view().shown == "0.5", "C, then 50 %: 0.5 (" .. tostring(view().shown) .. ")")
    local Screen = require("device").screen
    if TOUCH[E.model] then E.tap({ 8, Screen:getHeight() - 8 }) else E.key("Back") end
end, after = 3 })
add({ fn = function(E)
    check(E, CW().open == nil, "closed (" .. (TOUCH[E.model] and "a tap outside it" or "Back") .. ")")
end, after = 1 })
shot("calc-5-closed")
openFromPanel()
add({ fn = function(E)
    check(E, CW().open ~= nil and view().shown == "0.5", "opened again: as it was left (0.5)")
end, after = 1 })
shot("calc-6-again")
-- a keyboard's Alt + the top row types digits too (the Kindle 3's digits); Space is =
add({ fn = function(E)
    if not KEYBOARD[E.model] then return end
    E.key("C"); E.combo("Alt", "W"); E.key("A"); E.combo("Alt", "E"); E.key("Space")
end, after = 3 })
add({ fn = function(E)
    if KEYBOARD[E.model] then check(E, view().shown == "5", "Alt + W, A, Alt + E, Space: 2 + 3 = 5 (" .. tostring(view().shown) .. ")") end
    local f = io.open(E.out .. "/calculator-checks.txt", "w")
    f:write(table.concat(checks, "\n") .. "\n")
    f:close()
end, after = 1 })
return s
