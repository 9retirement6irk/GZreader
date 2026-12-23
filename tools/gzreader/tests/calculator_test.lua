-- The quick panel's Calculator: its sums (gzreader_calculator.lua), a key at
-- a time as a phone's calculator does them. No widgets: the window is driven
-- in the emulator (emulator/calculator.lua).
--   luajit calculator_test.lua <plugin dir>
local PLUGIN = arg[1]
package.path = PLUGIN .. "/?.lua;" .. package.path

local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end

local Calc = require("gzreader_calculator")
local M = Calc.MINUS

--- A new calculator with `keys` pressed (a string: each character a key, "n" for ±,
--- "<" for ⌫, "C"; or a list of keys). Returns the state and what it shows.
local function run(keys, st)
    st = st or Calc.new()
    if type(keys) == "string" then
        local map = { n = "neg", ["<"] = "back" }
        for ch in keys:gmatch(".") do Calc.press(st, map[ch] or ch) end
    else
        for _i, k in ipairs(keys) do Calc.press(st, k) end
    end
    return st, Calc.view(st)
end

local function shows(keys) return select(2, run(keys)).shown end
local function line(keys) return select(2, run(keys)).line end

---------------------------------------------------------------- typing a number
check(shows("") == "0" and line("") == "", "a new calculator shows 0, and no sum above it")
check(shows("123") == "123" and shows("1234567") == "1,234,567", "digits make the number, grouped in threes")
check(shows("005") == "5" and shows("0.5") == "0.5" and shows(".") == "0." and shows(".5") == "0.5", "no leading zeros; the point alone is 0.")
check(shows("1..5") == "1.5" and shows("1.5.2") == "1.52", "a second point does nothing")
check(shows("1234.50") == "1,234.50", "…the number as typed (its zeros after the point too)")
check(shows("12345678901234567") == "123,456,789,012,345", "15 digits at most")
check(shows("n") == M .. "0" and shows("n5") == M .. "5" and shows("5n") == M .. "5" and shows("5nn") == "5",
    "± turns the sign (before a digit: a negative number to come)")

---------------------------------------------------------------- the sums
check(shows("2+3=") == "5" and line("2+3=") == "2 + 3 =", "= works it out; the line above says the sum")
check(shows("2+3*4=") == "14" and line("2+3*4=") == "2 + 3 \u{00D7} 4 =", "× and ÷ before + and −")
check(shows("10-4/2=") == "8" and shows("10/4=") == "2.5" and shows("7-9=") == M .. "2", "− and ÷ (a negative answer with a real minus)")
check(shows("2+3*") == "3" and line("2+3*") == "2 + 3 \u{00D7}" and shows("2*3*") == "6" and shows("2+3+") == "5" and shows("2*3+") == "6",
    "after an operator: what the sum comes to so far (the part being multiplied after ×)")
check(line("2+*") == "2 \u{00D7}" and shows("2+*3=") == "6", "an operator after another takes its place")
check(shows("2+3==") == "8" and line("2+3==") == "5 + 3 =" and shows("2*3===") == "54", "= again does the last step once more")
check(shows("2+3=+1=") == "6" and line("2+3=+1=") == "5 + 1 =", "an operator after = goes on from the answer")
check(shows("2+3=7") == "7" and line("2+3=7") == "" and shows("2+3=7+1=") == "8", "a digit after = starts a new sum")
check(shows("5=") == "5" and line("5=") == "" and shows("12+=") == "12", "= with one number, or after an operator, is that number")
check(shows("=") == "0" and shows("+") == "0" and line("+") == "0 +" and shows("+5=") == "5", "an operator first goes on from 0")
check(shows("5*n3=") == M .. "15" and line("5*n3=") == "5 \u{00D7} " .. M .. "3 =", "± after an operator: a negative number")
check(shows("0.1+0.2=") == "0.3" and shows("1.1*1.1=") == "1.21" and shows("4.35*100=") == "435" and shows("1-0.9=") == "0.1",
    "answers without the binary fractions' tails")
check(shows("1/3=") == "0.333333333333" and shows("2/3=") == "0.666666666667", "a fraction to 12 significant digits")
check(shows("99999999*99999999=") == "9.9999998e15", "a number beyond 15 digits as 9.9999998e15")
check(shows("123456789012345+0=") == "123,456,789,012,345", "…a whole number of 15 digits in full")

---------------------------------------------------------------- % ± ⌫ C
check(shows("50%") == "0.5" and shows("200+10%") == "20" and shows("200+10%=") == "220" and shows("200-10%=") == "180",
    "% a hundredth, or after + and − that share of what's before")
check(shows("50*10%=") == "5" and shows("50/10%=") == "500", "…after × and ÷ a hundredth")
check(shows("50%3") == "3", "…a digit after % starts a new number")
check(shows("2+3=%") == "0.05" and line("2+3=%") == "", "% of an answer")
check(shows("2+3=n") == M .. "5" and shows("2+3=n+1=") == M .. "4", "± of an answer, and on from it")
check(shows("123<") == "12" and shows("1<") == "0" and shows("n5<") == "0", "⌫ takes back the last digit")
check(shows("5+<") == "5" and line("5+<") == "" and shows("5+<6") == "56", "…with nothing typed: the operator, and the number before it can be typed on")
check(shows("5+6<") == "5" and line("5+6<") == "5 +", "…the last digit gone: the sum so far shown again")
check(shows("2+3=<") == "5" and line("2+3=<") == "2 + 3 =", "…not an answer")
check(shows("12+3C") == "0" and line("12+3C") == "" and shows("2+3=C=") == "0", "C clears everything (and = after it does nothing)")

---------------------------------------------------------------- errors
local st, v = run("5/0=")
check(v.err == "zero" and v.shown == nil and v.line == "5 \u{00F7} 0", "dividing by 0: an error, the sum above it")
v = select(2, run("7", st))
check(v.err == nil and v.shown == "7" and v.line == "", "…until the next key (a digit starts the new number)")
st, v = run("5/0*")
check(v.err == "zero" and v.line == "5 \u{00F7} 0 \u{00D7}", "…found as soon as an operator follows")
v = select(2, run("+", st))
check(v.err == nil and v.shown == "0" and v.line == "", "…an operator after it only clears it")
st = run("999999999999999*999999999999999")
for _i = 1, 30 do
    Calc.press(st, "=")
    if st.err then break end
end
check(Calc.view(st).err == "big", "an answer too large for a number: an error")
check(Calc.format(1 / 0) == nil and Calc.format(0 / 0) == nil and Calc.evaluate({ 1, "/", 0 }) == nil, "…nothing shown for infinity or not a number")

---------------------------------------------------------------- numbers as shown
check(Calc.format(0) == "0" and Calc.format(-0.0) == "0" and Calc.format(-1234.5) == M .. "1,234.5", "no −0; the minus a real one")
check(Calc.format(1e20) == "1e20" and Calc.format(1.5e-7) == "1.5e-7" and Calc.format(-2.5e30) == M .. "2.5e30", "exponents written short")
check(Calc.format(0.001) == "0.001" and Calc.format(1234567.891) == "1,234,567.891", "small and grouped numbers")
check(Calc.plain(0.05) == "0.05" and Calc.plain(1e-7) == "1e-7" and Calc.plain(-12) == "-12" and Calc.plain(1 / 3) == "0.333333333333",
    "a number to type on (⌫ and %): no grouping")
check(Calc.group("-1234567.25") == M .. "1,234,567.25" and Calc.group("123") == "123" and Calc.group("1e-07") == "1e-7", "grouping")
check(Calc.evaluate({ 2, "+", 3, "*", 4, "-", 6, "/", 3 }) == 12 and Calc.evaluate({}) == nil, "the sum, × and ÷ first")
check(Calc.running({ 2, "+", 3, "*" }) == 3 and Calc.running({ 2, "*", 3, "-" }) == 6 and Calc.running({ 1, "+", 2, "*", 3, "/" }) == 6,
    "what a sum comes to so far")

---------------------------------------------------------------- the window's size and keys
-- (gzreader_calcwindow.lua with stand-ins for KOReader's widgets: only its pure parts are used)
local function class()
    local C = {}
    C.__index = C
    function C:extend(o) o = o or {}; o.__index = o; return setmetatable(o, { __index = self }) end
    function C:new(o) o = setmetatable(o or {}, self); if o.init then o:init() end; return o end
    return C
end
local stub = function(t) return function() return t end end
package.preload["ffi/blitbuffer"] = stub({ gray = function(x) return x end, COLOR_BLACK = 0, COLOR_WHITE = 1, COLOR_GRAY_4 = 0.7 })
package.preload["device"] = stub({ screen = { scaleBySize = function(_s, x) return x end }, input = {}, hasDPad = function() return false end })
package.preload["ui/widget/focusmanager"] = function() return class() end
package.preload["ui/widget/container/inputcontainer"] = function() return class() end
package.preload["ui/font"] = stub({ getFace = function() return {} end })
package.preload["ui/geometry"] = stub({ new = function(_s, g) return g end })
package.preload["ui/gesturerange"] = stub({ new = function(_s, g) return g end })
package.preload["ui/widget/iconwidget"] = function() return class() end
package.preload["ui/size"] = stub({ border = { window = 2 } })
package.preload["ui/widget/textwidget"] = function() return class() end
package.preload["ui/uimanager"] = stub({})
package.preload["util"] = stub({ splitToChars = function(text) local t = {}; for c in text:gmatch(".") do t[#t + 1] = c end; return t end })
package.preload["gzreader_log"] = stub({ info = function() end, warn = function() end })
package.preload["gzreader_touch"] = stub({ on = function() return false end, keys = function() return false end })
package.preload["gettext"] = stub(function(text) return text end)
package.preload["gzreader_rotation"] = stub({ follow = function() end })
local CW = require("gzreader_calcwindow")
local id = function(x) return x end
local function fits(b, sw, sh)
    return b.x >= 0 and b.y >= 0 and b.x + b.w <= sw and b.y + b.h <= sh and b.kh >= 34
        and b.pad * 2 + 4 * b.kw + 3 * b.gap <= b.w
end
local k3 = CW.box(600, 800, id, true)
check(fits(k3, 600, 800) and k3.w == 400 and k3.kw >= 80 and k3.hint_h > 0, "the window on a Kindle 3: 400 wide, keys about 80 across, the key hints under them")
local land = CW.box(800, 600, id, true)
check(fits(land, 800, 600), "…turned on its side, it still fits (" .. land.h .. " of 600 high)")
local low = CW.box(600, 300, id, false)
check(low.kh == 34 and low.x >= 0 and low.y == 0, "a very short screen: the keys no shorter than 34, from its top")
local scribe = CW.box(1860, 2480, function(x) return math.floor(x * 1.9) end, false)
check(fits(scribe, 1860, 2480) and scribe.w == 760 and scribe.hint_h == 0, "a Scribe: the same window, scaled, in the middle")
local letters, presses, ok_keys = {}, 0, true
for _r, row in ipairs(CW.KEYS) do
    check(#row == 4, "a row of four keys")
    for _c, spec in ipairs(row) do
        presses = presses + 1
        if spec.badge then
            ok_keys = ok_keys and not letters[spec.badge]
            letters[spec.badge] = spec.key
        end
        ok_keys = ok_keys and type(spec.keys) == "table" and #spec.keys > 0 and (spec.label or spec.icon) ~= nil
        local cs = Calc.new()
        Calc.press(cs, "5"); Calc.press(cs, spec.key)
        ok_keys = ok_keys and Calc.view(cs) ~= nil
    end
end
check(#CW.KEYS == 5 and presses == 20 and ok_keys, "20 keys, each with a label or a picture and keys that press it; no letter used twice")
check(letters.Q == "1" and letters.P == "0" and letters.A == "+" and letters.S == "-" and letters.X == "*" and letters.D == "/"
    and letters.H == "%" and letters.N == "neg", "the keyboard's letters: Q to P the digits, A + S − X × D ÷, H %, N ±")
check(CW.errorText("zero") == "Can't divide by 0" and CW.errorText("big") == "Too large", "the errors' words")

print(string.format("calculator: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
