--[[--
The calculator's sums (the quick panel's Calculator: gzreader_calcwindow.lua),
as a phone's calculator does them, one key at a time:

- digits and the point make the number being typed (15 digits at most);
- + − × ÷ go between numbers, × and ÷ before + and − (2 + 3 × 4 = 14). The
  line above the number shows the sum so far ("12 + 3 ×"), and the number
  shows what it comes to so far: the whole sum after + or −, the part being
  multiplied or divided after × or ÷. An operator pressed after another one
  takes its place;
- = works it out; = again does the last step once more (2 + 3 = = gives 8).
  An operator after = goes on from the answer, a digit starts a new sum;
- % makes the number a hundredth of itself, or after + or − that share of
  what's before it (200 + 10 % is 200 + 20);
- ± turns the number's sign (before any digit: a negative number to come);
- ⌫ takes back the last digit typed (with nothing typed, the operator, and the
  number before it can be typed on); C clears everything;
- dividing by 0, or an answer too large for a number, shows an error until the
  next key.

No widgets: a state is a plain table (Calc.new), Calc.press changes it, and
Calc.view says what to show. The numbers are never logged.
]]

local Calc = {
    MAX_DIGITS = 15, -- digits in a number typed
    SHOWN = 12,      -- significant digits of an answer with a fraction (a whole number up to 15 digits is shown whole)
    MINUS = "\u{2212}",
    -- (how an operator is written on the line above the number)
    SIGN = { ["+"] = "+", ["-"] = "\u{2212}", ["*"] = "\u{00D7}", ["/"] = "\u{00F7}" },
}

local function isOp(t) return t == "+" or t == "-" or t == "*" or t == "/" end

local function finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end

--- A new calculator: nothing typed, 0 shown.
function Calc.new()
    return { tokens = {}, entry = nil, value = 0, done = false, sum = nil, last = nil, err = nil, replace = nil }
end

local function reset(st)
    st.tokens, st.entry, st.value, st.done, st.sum, st.last, st.err, st.replace = {}, nil, 0, false, nil, nil, nil, nil
end

---------------------------------------------------------------- numbers as shown

--- A number's text (as typed, or as Lua writes it) with its digits grouped in
--- threes ("1,234.5"), a real minus sign, and an exponent written short
--- ("1.5e20", "2e-7"). Pure.
function Calc.group(s)
    s = tostring(s or "")
    local sign, rest = s:match("^(%-?)(.*)$")
    local minus = sign == "-" and Calc.MINUS or ""
    local mant, exp = rest:match("^([^eE]+)[eE]([-+]?%d+)$")
    if mant then
        if mant:find(".", 1, true) then mant = mant:gsub("0+$", ""):gsub("%.$", "") end
        return minus .. mant .. "e" .. tostring(tonumber(exp))
    end
    local int, frac = rest:match("^(%d*)(.*)$")
    int = int:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return minus .. int .. frac
end

--- A number as the display shows it (Calc.group): a whole number of up to 15
--- digits in full, any other up to SHOWN significant digits (so 0.1 + 0.2 is
--- 0.3). nil for no number (infinite, not a number). Pure.
function Calc.format(v)
    if not finite(v) then return nil end
    if v == 0 then return "0" end -- (and never "−0")
    if v == math.floor(v) and math.abs(v) < 1e15 then return Calc.group(string.format("%.0f", v)) end
    return Calc.group(string.format("%." .. Calc.SHOWN .. "g", v))
end

--- A number as a typed one (no grouping, Lua's minus): what ⌫ edits, and %'s answer. Pure.
function Calc.plain(v)
    if not finite(v) then return "0" end
    if v == 0 then return "0" end
    if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%.0f", v) end
    return (string.format("%." .. Calc.SHOWN .. "g", v):gsub("e%+?(%-?)0*(%d)", "e%1%2"))
end

--- The sum so far as the line above the number writes it ("12 + 3 ×"). Pure.
function Calc.lineOf(tokens)
    local parts = {}
    for _i, t in ipairs(tokens or {}) do
        parts[#parts + 1] = type(t) == "number" and (Calc.format(t) or "?") or Calc.SIGN[t] or tostring(t)
    end
    return table.concat(parts, " ")
end

---------------------------------------------------------------- working it out

--- What `tokens` ({ n, op, n, op, … n }) come to, × and ÷ first: the number, or
--- nil and why ("zero": divided by 0; "big": too large for a number). Pure.
function Calc.evaluate(tokens)
    if type(tokens) ~= "table" or type(tokens[1]) ~= "number" then return nil, "empty" end
    local terms, ops = { tokens[1] }, {}
    for i = 2, #tokens - 1, 2 do
        local op, b = tokens[i], tokens[i + 1]
        if type(b) ~= "number" then return nil, "empty" end
        if op == "*" then
            terms[#terms] = terms[#terms] * b
        elseif op == "/" then
            if b == 0 then return nil, "zero" end
            terms[#terms] = terms[#terms] / b
        else
            ops[#ops + 1] = op
            terms[#terms + 1] = b
        end
    end
    local v = terms[1]
    for i, op in ipairs(ops) do
        if op == "+" then v = v + terms[i + 1] else v = v - terms[i + 1] end
    end
    if not finite(v) then return nil, "big" end
    return v
end

--- What the sum comes to so far, `tokens` ending with an operator: the whole sum
--- before a + or −, the part being multiplied or divided before a × or ÷. Pure.
function Calc.running(tokens)
    local n = #tokens - 1
    local start = 1
    local op = tokens[#tokens]
    if op == "*" or op == "/" then
        for i = n - 1, 2, -2 do
            if tokens[i] == "+" or tokens[i] == "-" then start = i + 1; break end
        end
    end
    local part = {}
    for i = start, n do part[#part + 1] = tokens[i] end
    return Calc.evaluate(part)
end

local function digitsIn(s)
    local n = 0
    for _d in s:gmatch("%d") do n = n + 1 end
    return n
end

local function fail(st, why)
    st.err = why
    st.sum = #st.tokens > 0 and Calc.lineOf(st.tokens) or st.sum
    st.tokens, st.entry, st.done, st.last, st.replace = {}, nil, false, nil, nil
end

--- The number being typed, as a number.
local function entryValue(st) return tonumber(st.entry) or 0 end

local function digit(st, d)
    if st.done then reset(st) end
    local e = st.entry
    if st.replace or not e then e, st.replace = "", nil end
    if e == "0" then e = "" elseif e == "-0" then e = "-" end
    if digitsIn(e) >= Calc.MAX_DIGITS then return end
    st.entry = e .. d
end

local function point(st)
    if st.done then reset(st) end
    local e = st.entry
    if st.replace or not e then e, st.replace = "", nil end
    if e:find(".", 1, true) or e:find("e", 1, true) then return end
    if e == "" or e == "-" then e = e .. "0" end
    st.entry = e .. "."
end

local function operator(st, op)
    if st.done then
        st.tokens, st.done, st.sum = { st.value or 0 }, false, nil
    elseif st.entry then
        st.tokens[#st.tokens + 1] = entryValue(st)
        st.entry, st.replace = nil, nil
    elseif #st.tokens == 0 then
        st.tokens = { st.value or 0 }
    elseif isOp(st.tokens[#st.tokens]) then
        table.remove(st.tokens) -- (one operator after another: the new one in its place)
    end
    st.tokens[#st.tokens + 1] = op
    local v, why = Calc.running(st.tokens)
    if not v then return fail(st, why) end
    st.value = v
end

local function equals(st)
    if st.done then
        -- = again: the last step once more
        local last = st.last
        if not last then return end
        local before = st.value or 0
        local v, why = Calc.evaluate({ before, last.op, last.b })
        if not v then return fail(st, why) end
        st.sum = Calc.lineOf({ before, last.op, last.b }) .. " ="
        st.value = v
        return
    end
    local toks = {}
    for i, t in ipairs(st.tokens) do toks[i] = t end
    if st.entry then
        toks[#toks + 1] = entryValue(st)
    elseif isOp(toks[#toks]) then
        table.remove(toks) -- (12 + = is 12)
    end
    if #toks == 0 then return end
    local v, why = Calc.evaluate(toks)
    if not v then
        st.tokens = toks
        return fail(st, why)
    end
    if #toks >= 3 then
        st.last = { op = toks[#toks - 1], b = toks[#toks] }
        st.sum = Calc.lineOf(toks) .. " ="
    else
        st.last, st.sum = nil, nil
    end
    st.tokens, st.entry, st.replace, st.value, st.done = {}, nil, nil, v, true
end

local function percent(st)
    if st.done then
        st.value, st.sum, st.last = (st.value or 0) / 100, nil, nil
        return
    end
    if not st.entry then return end
    local x = entryValue(st)
    local op = st.tokens[#st.tokens]
    if op == "+" or op == "-" then
        -- (that share of what's before it: 200 + 10 % is 200 + 20)
        local before = {}
        for i = 1, #st.tokens - 1 do before[i] = st.tokens[i] end
        local base = Calc.evaluate(before) or 0
        x = base * x / 100
    else
        x = x / 100
    end
    st.entry, st.replace = Calc.plain(x), true
end

local function negate(st)
    if st.entry then
        if st.entry:sub(1, 1) == "-" then st.entry = st.entry:sub(2) else st.entry = "-" .. st.entry end
    elseif not st.done and #st.tokens == 0 and (st.value or 0) == 0 then
        st.entry = "-0" -- (nothing typed yet: a negative number to come)
    elseif st.done or #st.tokens == 0 then
        st.value, st.sum, st.last = -(st.value or 0), nil, nil
        if st.value == 0 then st.value = 0 end -- (no "−0")
    else
        st.entry = "-0" -- (after an operator: a negative number to come)
    end
end

local function back(st)
    if st.done then return end
    if st.entry then
        local e = st.entry:sub(1, -2)
        if e == "" or e == "-" or e:match("[eE][-+]?$") then e = nil end
        st.entry, st.replace = e, nil
        if not e and #st.tokens > 0 then
            local v = Calc.running(st.tokens)
            if v then st.value = v end
        elseif not e then
            st.value = 0
        end
        return
    end
    if #st.tokens == 0 then return end
    if isOp(st.tokens[#st.tokens]) then table.remove(st.tokens) end
    local n = table.remove(st.tokens)
    if n then st.entry = Calc.plain(n) end
end

--- Press `key` on calculator `st`: "0"–"9", ".", "+", "-", "*", "/", "=",
--- "%", "neg" (±), "back" (⌫), "C". After an error any key clears it first
--- (a digit or the point then starts the new number). Returns `st`.
function Calc.press(st, key)
    if st.err then
        reset(st)
        if not (key:match("^%d$") or key == ".") then return st end
    end
    if key:match("^%d$") then digit(st, key)
    elseif key == "." then point(st)
    elseif isOp(key) then operator(st, key)
    elseif key == "=" then equals(st)
    elseif key == "%" then percent(st)
    elseif key == "neg" then negate(st)
    elseif key == "back" then back(st)
    elseif key == "C" then reset(st)
    end
    return st
end

--- What the calculator shows: { line = the sum above the number (may be ""),
--- shown = the number as text, err = "zero" | "big" (shown is nil then) }. Pure.
function Calc.view(st)
    if st.err then return { line = st.sum or "", err = st.err } end
    local shown = st.entry and Calc.group(st.entry) or Calc.format(st.value or 0) or "0"
    local line = st.done and (st.sum or "") or Calc.lineOf(st.tokens)
    return { line = line, shown = shown }
end

return Calc
