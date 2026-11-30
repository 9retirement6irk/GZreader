--[[--
Scents in the House tab: the perfumes you wear and the home's fragrance,
kept in Home Assistant (gzreader_house.lua shows a Scents plate in the
hallway; gzreader_scentview.lua draws the pages).

What's read, all from Home Assistant (the same lists and helpers the
Fragrance Cards dashboard cards read):

- to-do lists, one item per scent, its description "Key: value" lines
  (Brand, Category, Pods, Pod level, Stars 4/5, Last used 2026-11-21,
  Notes, Feels; a perfume also Accords, Image, Parfumo score, Longevity,
  Sillage, Season votes, Occasion votes, Type, Inspired by…). A list is
  a perfume list, Pura pods, Scentsy bars or candles by its name;
- the picks: input_text.wear_suggestion_day / _evening and wear_scores
  (what to wear), input_text.scent_suggestion_<room> and
  scent_scores_<room> (each room's scent today);
- each room's Pura (select.<room>_diffuser_fragrance and its slots'
  sensors), Scentsy bar (input_select.<room>_scentsy_bar), warmers (the
  Scentsy switches in the Pura's area) and candle warmer lamp.

One POST /api/template (TEMPLATE) brings the picks and the rooms, and one
todo.get_items (?return_response) the lists. Changes: todo.update_item
(only the lines that change; the rest of the description is kept as it
is), todo.add_item, and Home Assistant's own scripts when they're there
(script.fragrance_feedback, script.scent_feedback,
script.scent_apply_suggestion), else the same done here.

Everything above the "client" part is pure and tested in run_tests.lua.
]]

local JSON = require("gzreader_json")
local Json = JSON
local _ = require("gettext")
local T = require("ffi/util").template

local Scents = {
    -- the lists, by what their entity id or name says
    KINDS = {
        { "perfume", { "fragrance", "perfume", "cologne" } },
        { "pura", { "pura" } },
        { "scentsy", { "scentsy" } },
        { "candle", { "candle" } },
    },
    -- the count line of each home list, and an open pod's level
    COUNT = { pura = "Pods", scentsy = "Bars", candle = "Candles" },
    LEVEL = { pura = "Pod level" },
    UNIT = { pura = _("pod"), scentsy = _("bar"), candle = _("candle") },
    LOW = 0.75,      -- less than this left is running low (an open pod at 52% is 0.52)
    WAITING = 30,    -- days a bottle not worn waits
}

Scents.TEMPLATE = [==[
{#- gzreader-scents-v1 -#}
{%- macro st(id) -%}{%- set s = states[id] if id else none -%}{{ ({'i': id, 's': s.state, 'lc': s.last_changed.isoformat(), 'n': s.name} if s else none) | to_json }}{%- endmacro -%}
{%- set rooms = states.input_text | selectattr('entity_id', 'match', 'input_text\\.scent_suggestion_') | rejectattr('entity_id', 'eq', 'input_text.scent_suggestion_whole_home') | list -%}
{"v":1,"lists":[{%- for t in states.todo -%}{%- if not loop.first %},{% endif %}{{ {'i': t.entity_id, 'n': t.name} | to_json }}{%- endfor -%}],
"day":{{ st('input_text.wear_suggestion_day') }},"evening":{{ st('input_text.wear_suggestion_evening') }},"scores":{{ st('input_text.wear_scores') }},
"wear_refresh":{{ ('input_button.refresh_wear_suggestion' if states.input_button.refresh_wear_suggestion else none) | to_json }},
"home_refresh":{{ ('input_button.refresh_scent_suggestions' if states.input_button.refresh_scent_suggestions else none) | to_json }},
"whole":{{ st('input_text.scent_suggestion_whole_home') }},
"scripts":{{ states.script | map(attribute='object_id') | select('in', ['fragrance_feedback', 'scent_feedback', 'scent_apply_suggestion']) | list | to_json }},
"candles":{{ states.input_select | selectattr('object_id', 'search', 'candle') | map(attribute='entity_id') | list | to_json }},
"lamps":{{ states.light | selectattr('object_id', 'search', 'candle_warmer') | map(attribute='entity_id') | list | to_json }},
"rooms":[
{%- for r in rooms -%}
{%- set k = r.object_id[17:] -%}
{%- set p = 'select.' ~ k ~ '_diffuser_fragrance' -%}
{%- set a = area_id(p) or area_id('input_select.' ~ k ~ '_scentsy_bar') -%}
{%- set inarea = area_entities(a) if a else [] -%}
{%- set warm = inarea | select('match', 'switch\\..*scentsy$') | list -%}
{%- if not warm and states['switch.' ~ k ~ '_scentsy'] -%}{%- set warm = ['switch.' ~ k ~ '_scentsy'] -%}{%- endif -%}
{%- if not loop.first %},{% endif -%}
{"k":{{ k | to_json }},"n":{{ (k | replace('_', ' ') | title) | to_json }},"s":{{ r.state | to_json }},"lc":{{ r.last_changed.isoformat() | to_json }},
"sc":{{ states('input_text.scent_scores_' ~ k) | to_json }},
"pura":{%- if states[p] -%}{"i":{{ p | to_json }},"s":{{ states(p) | to_json }},"o":{{ state_attr(p, 'options') | to_json }},
"in":{{ states('select.' ~ k ~ '_diffuser_intensity') | to_json }},"io":{{ state_attr('select.' ~ k ~ '_diffuser_intensity', 'options') | to_json }},
"b":[{%- for n in [1, 2] -%}{%- if not loop.first %},{% endif -%}{"n":{{ states('sensor.' ~ k ~ '_diffuser_slot_' ~ n ~ '_fragrance') | to_json }},"r":{{ states('sensor.' ~ k ~ '_diffuser_slot_' ~ n ~ '_fragrance_remaining') | to_json }},"p":{{ state_attr('sensor.' ~ k ~ '_diffuser_slot_' ~ n ~ '_fragrance', 'entity_picture') | to_json }},"c":{{ state_attr('sensor.' ~ k ~ '_diffuser_slot_' ~ n ~ '_fragrance', 'color') | to_json }}}{%- endfor -%}]}{%- else -%}null{%- endif -%},
"bar":{{ st('input_select.' ~ k ~ '_scentsy_bar') }},
"warm":[{%- for w in warm -%}{%- if not loop.first %},{% endif %}{{ st(w) }}{%- endfor -%}],
"candle":{{ (inarea | select('match', 'input_select\\..*candle') | list + [none])[0] | to_json }},
"lamp":{{ (inarea | select('match', 'light\\..*candle_warmer') | list + [none])[0] | to_json }}}
{%- endfor -%}
]}
]==]

---------------------------------------------------------------- the words

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
Scents.trim = trim

local function str(v) return type(v) == "string" and v ~= "" and v or nil end

--- A description's "Key: value" lines: { [key] = value }.
function Scents.parseDesc(desc)
    local f = {}
    for line in (tostring(desc or "") .. "\n"):gmatch("(.-)\r?\n") do
        local k, v = line:match("^([^:]+):%s*(.-)%s*$")
        if k and #k <= 40 then f[trim(k)] = v end
    end
    return f
end

--- The description with `changes` ({ key = value }, value false: the line
--- taken out) made; every other line kept as it was. A key it doesn't have
--- goes at the end.
function Scents.setFields(desc, changes)
    local lines = {}
    for line in (tostring(desc or "") .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = line end
    while #lines > 0 and lines[#lines] == "" do lines[#lines] = nil end
    local done, out = {}, {}
    for _i, line in ipairs(lines) do
        local k = line:match("^([^:]+):")
        k = k and #k <= 40 and trim(k) or nil
        if k and changes[k] ~= nil then
            if not done[k] and changes[k] ~= false then out[#out + 1] = k .. ": " .. tostring(changes[k]) end
            done[k] = true
        else
            out[#out + 1] = line
        end
    end
    local keys = {}
    for k, v in pairs(changes) do if not done[k] and v ~= false then keys[#keys + 1] = k end end
    table.sort(keys)
    for _i, k in ipairs(keys) do out[#out + 1] = k .. ": " .. tostring(changes[k]) end
    return table.concat(out, "\n")
end

--- The first number in a value ("6.5/10" → 6.5, "2 (1 open)" → 2, "?/10"
--- nil), or nil.
function Scents.lead(v)
    -- (out of 10: the number before the slash, "?/10" none)
    local n = tostring(v or ""):match("^[^/]*"):match("%-?%d+%.?%d*")
    return n and tonumber(n) or nil
end

--- "4/5" → 4; "unrated", "4.5/5" or nothing → 0.
function Scents.stars(v)
    local n = tostring(v or ""):match("^%s*([0-5])%s*/%s*5")
    return n and tonumber(n) or 0
end

--- "Spring 30%, Summer 27%, …" → { { "Spring", 30 }, … }, largest first.
function Scents.votes(v)
    local out = {}
    for part in tostring(v or ""):gmatch("[^,]+") do
        local name, pct = part:match("^%s*(.-)%s+(%d+%.?%d*)%%%s*$")
        if name and name ~= "" then out[#out + 1] = { name, tonumber(pct) } end
    end
    table.sort(out, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
    return out
end

local DASHES = { "\226\128\148", "\226\128\147" } -- — and –

--- "head — reason": head, reason. Only on a long dash with spaces round
--- it (a name can hold a hyphen: "Mahogany - Teakwood").
local function splitDash(t)
    for _i, d in ipairs(DASHES) do
        local a, b = t:find("%s+" .. d .. "%s+")
        if a then return trim(t:sub(1, a - 1)), trim(t:sub(b + 1)) end
    end
    return trim(t), ""
end

local function unset(t) return t == nil or t == "" or t == "unknown" or t == "unavailable" end

--- What to wear: "Name (93) — reason" → { name, score, reason }, or nil.
function Scents.parseWear(text)
    local t = trim(text)
    if unset(t) then return nil end
    local head, reason = splitDash(t)
    local name, score = head:match("^(.-)%s*%((%d+)%)%s*$")
    return { name = trim(name or head), score = tonumber(score), reason = reason }
end

local NEW = "\240\159\134\149" -- 🆕

--- A room's pick: "Pura: slot 1 Simmered Cider, medium (68) — reason",
--- "Scentsy: 🆕Stargazing (65) — …", "Candle: Balsam Fir (88) — …" →
--- { kind = "pura" | "scentsy" | "candle" | "text", name, slot, intensity,
--- score, reason, new }, or nil.
function Scents.parsePick(text)
    local t = trim(text)
    if unset(t) then return nil end
    local head, reason = splitDash(t)
    local new = head:find(NEW, 1, true) ~= nil
    head = trim(head:gsub(NEW, ""):gsub("%s%s+", " "))
    local score
    local h2, sc = head:match("^(.-)%s*%((%d+)%)$")
    if h2 then head, score = h2, tonumber(sc) end
    local kind, rest = head:match("^(%a+):%s*(.*)$")
    kind = kind and kind:lower()
    local p = { reason = reason, new = new, score = score }
    if kind == "pura" then
        local slot, r = rest:match("^[Ss]lot%s*(%d)%s+(.*)$")
        if not slot then r = rest:gsub("^[Ss]wap%s+in%s+", ""):gsub("^[Ss]wap%s+", "") end
        local name, intensity = r:match("^(.-),%s*(%a+)$")
        p.kind, p.slot, p.name, p.intensity = "pura", tonumber(slot), trim(name or r), intensity and intensity:lower()
    elseif kind == "scentsy" or kind == "candle" then
        p.kind, p.name = kind, trim(rest)
    else
        p.kind, p.name = "text", head
    end
    return p
end

--- "Name 93 · Name 88 · …" → { { name, score } … }.
function Scents.scores(text)
    local out = {}
    if unset(trim(text)) then return out end
    for part in (tostring(text) .. "\194\183"):gmatch("(.-)\194\183") do
        part = trim(part)
        if part ~= "" then
            local name, n = part:match("^(.-)%s+(%d+)$")
            out[#out + 1] = { name = trim(name or part), score = tonumber(n) }
        end
    end
    return out
end

---------------------------------------------------------------- dates

--- "YYYY-MM-DD" of `t` (os.time), local.
function Scents.today(t) return os.date("%Y-%m-%d", t or os.time()) end

local function dayNumber(ymd)
    local y, m, d = tostring(ymd or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not y then return nil end
    return math.floor(os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }) / 86400 + 0.5)
end

--- Days from `ymd` to `today` (both YYYY-MM-DD), or nil.
function Scents.daysSince(ymd, today)
    local a, b = dayNumber(ymd), dayNumber(today or Scents.today())
    if not (a and b) then return nil end
    return b - a
end

--- "worn today", "worn 3 days ago", "never worn"…
function Scents.wornAgo(ymd, today)
    local d = Scents.daysSince(ymd, today)
    if not d then return _("never worn") end
    if d <= 0 then return _("worn today") end
    if d == 1 then return _("worn yesterday") end
    if d < 14 then return T(_("worn %1 days ago"), d) end
    if d < 60 then return T(_("worn %1 weeks ago"), math.floor(d / 7 + 0.5)) end
    return T(_("worn %1 months ago"), math.floor(d / 30 + 0.5))
end

--- Home Assistant's time ("2026-11-29T04:05:20.95+00:00") as the local
--- day (YYYY-MM-DD), or nil.
function Scents.localDay(iso)
    local y, mo, d, h, mi, sec, sign, oh, om = tostring(iso or ""):match("^(%d+)%-(%d+)%-(%d+)T(%d+):(%d+):(%d+)[%.%d]*([%+%-])(%d%d):?(%d%d)$")
    if not y then return nil end
    local t = { year = tonumber(y), month = tonumber(mo), day = tonumber(d), hour = tonumber(h), min = tonumber(mi), sec = tonumber(sec) }
    -- (os.time reads a table as local time: take the local offset back off)
    local now = os.time()
    local here = os.time(os.date("*t", now)) - os.time(os.date("!*t", now))
    local utc = os.time(t) + here - (sign == "-" and -1 or 1) * (tonumber(oh) * 3600 + tonumber(om) * 60)
    return os.date("%Y-%m-%d", utc)
end

---------------------------------------------------------------- the lists

--- Which list is which: { perfume = id, pura = id, scentsy = id, candle =
--- id } from the to-do lists ({ { i = id, n = name } … }), by their ids and
--- names; the first of each kind.
function Scents.classify(lists)
    local out = {}
    for _i, l in ipairs(lists or {}) do
        local hay = (tostring(l.i or "") .. " " .. tostring(l.n or "")):lower()
        for _j, kd in ipairs(Scents.KINDS) do
            local kind = kd[1]
            if not out[kind] then
                for _k, word in ipairs(kd[2]) do
                    if hay:find(word, 1, true) then out[kind] = l.i break end
                end
                if out[kind] == l.i then break end
            end
        end
    end
    return out
end

local function split(v)
    local out = {}
    for part in tostring(v or ""):gmatch("[^,]+") do
        part = trim(part)
        if part ~= "" and part:lower() ~= "unknown" then out[#out + 1] = part end
    end
    return out
end
Scents.split = split

local function ymd(v)
    v = trim(v)
    return v:match("^%d%d%d%d%-%d%d%-%d%d$") and v or nil
end

--- A perfume bottle from its to-do item ({ uid, summary, description, status }).
function Scents.bottle(it)
    local f = Scents.parseDesc(it.description)
    local accords = split(f.Accords)
    local parfumo = trim(f.Parfumo)
    return {
        uid = it.uid, name = trim(it.summary), desc = it.description or "", f = f, done = it.status == "completed",
        brand = str(f.Brand), dupe = str(f["Inspired by"]) or str(f["Dupe of"]), stars = Scents.stars(f.Stars),
        last = ymd(f["Last used"]), image = str(trim(f.Image)), accords = accords, family = accords[1] or _("Unsorted"),
        kind = str(f.Type), size = str(f.Size), notes = (f.Notes and f.Notes ~= "unknown") and str(f.Notes) or nil,
        score = Scents.lead(f["Parfumo score"]), longevity = Scents.lead(f.Longevity), sillage = Scents.lead(f.Sillage),
        seasons = Scents.votes(f["Season votes"]), occasions = Scents.votes(f["Occasion votes"]),
        liked = Scents.lead(f.Liked) or 0, disliked = Scents.lead(f.Disliked) or 0,
        mine = str(f.Season), rule = str(f.Suggestions) or str(f.Suggestion),
        pending = parfumo == "", not_found = parfumo:lower():match("^not found") ~= nil,
    }
end

--- A home scent (a Pura pod, a Scentsy bar, a candle) from its item, on
--- a list of `kind`: { uid, name, count, level (0–100), others ("1 car
--- refill"), family, stars, last, notes, feels, … }.
function Scents.stockItem(it, kind)
    local f = Scents.parseDesc(it.description)
    local key, lkey = Scents.COUNT[kind] or "Count", Scents.LEVEL[kind]
    local count = Scents.lead(f[key])
    if count == nil then count = 1 end
    local level = lkey and Scents.lead(f[lkey]) or nil
    local others = {}
    for k, v in pairs(f) do
        local n = Scents.lead(v)
        if k ~= key and n and n > 0 and (k:lower() == "car refills" or k:lower() == "bricks" or k:lower() == "refills") then
            others[#others + 1] = n .. " " .. (n == 1 and k:lower():gsub("s$", "") or k:lower())
        end
    end
    table.sort(others)
    return {
        uid = it.uid, name = trim(it.summary), desc = it.description or "", f = f, kind = kind, done = it.status == "completed",
        count = math.max(0, math.floor(count)), level = level and math.max(0, math.min(100, level)) or 100, has_level = level ~= nil,
        count_key = key, level_key = lkey, others = others, brand = str(f.Brand), family = str(f.Category) or _("Other"),
        stars = Scents.stars(f.Stars), last = ymd(f["Last used"]), notes = str(f.Notes), feels = str(f.Feels), season = str(f.Season),
    }
end

--- How much is left: 2 pods with the open one at 52% → 1.52.
function Scents.remaining(s)
    if s.count <= 0 then return 0 end
    return s.count - 1 + s.level / 100
end

--- Running low: less than Scents.LOW left. Why, in words, or nil.
function Scents.lowWhy(s)
    if Scents.remaining(s) >= Scents.LOW then return nil end
    local unit = Scents.UNIT[s.kind] or _("one")
    if s.count <= 0 then
        if #s.others > 0 then return T(_("only %1"), table.concat(s.others, ", ")) end
        return _("none left")
    end
    if s.level < 100 then return T(_("last %1, %2%"), unit, math.floor(s.level + 0.5)) end
    return T(_("last %1"), unit)
end

--- A bottle by the name a pick gives: the same name (case aside), else one
--- whose name holds it or is held in it, else nil.
function Scents.find(bottles, name)
    local want = trim(name):lower()
    if want == "" then return nil end
    for _i, b in ipairs(bottles or {}) do if b.name:lower() == want then return b end end
    for _i, b in ipairs(bottles or {}) do
        local n = b.name:lower()
        if #n >= 4 and (want:find(n, 1, true) or n:find(want, 1, true)) then return b end
    end
    return nil
end

--- The model: what the pages show, from the template's answer and the
--- lists' items ({ [list id] = { items } }). Pure.
function Scents.model(t, lists)
    t = type(t) == "table" and t or {}
    local m = { lists = Scents.classify(t.lists), rooms = {}, bottles = {}, stock = {}, pod_pictures = {},
        scripts = {}, wear_refresh = str(t.wear_refresh), home_refresh = str(t.home_refresh) }
    for _i, s in ipairs(type(t.scripts) == "table" and t.scripts or {}) do m.scripts[s] = true end
    local function st(o) return type(o) == "table" and o or nil end
    m.day = st(t.day) and Scents.parseWear(t.day.s)
    if m.day then m.day.at = t.day.lc end
    m.evening = st(t.evening) and Scents.parseWear(t.evening.s)
    if m.evening then m.evening.at = t.evening.lc end
    m.scores = st(t.scores) and Scents.scores(t.scores.s) or {}
    m.whole = st(t.whole) and str(trim(t.whole.s)) or nil
    if m.whole and unset(m.whole) then m.whole = nil end
    local candles = type(t.candles) == "table" and t.candles or {}
    local lamps = type(t.lamps) == "table" and t.lamps or {}
    for _i, r in ipairs(type(t.rooms) == "table" and t.rooms or {}) do
        local room = { key = r.k, name = r.n or r.k, pick = Scents.parsePick(r.s), scores = Scents.scores(r.sc), warmers = {} }
        if st(r.pura) then
            local p = r.pura
            room.pura = { id = p.i, state = p.s, intensity = p["in"], intensities = {}, slots = {} }
            for _j, o in ipairs(type(p.io) == "table" and p.io or {}) do if o ~= "off" then room.pura.intensities[#room.pura.intensities + 1] = o end end
            for j, b in ipairs(type(p.b) == "table" and p.b or {}) do
                local name = not unset(b.n) and b.n ~= "none" and b.n or nil
                local hex = type(b.c) == "string" and b.c:match("^#%x%x%x%x%x%x$") or nil
                room.pura.slots[j] = { n = j, name = name, left = Scents.lead(b.r), on = p.s == ("slot_" .. j), picture = str(b.p), color = hex }
                if name and str(b.p) and not m.pod_pictures[name:lower()] then m.pod_pictures[name:lower()] = { picture = b.p, color = hex } end
            end
        end
        if st(r.bar) and not unset(r.bar.s) and r.bar.s:lower() ~= "none" then room.bar = { id = r.bar.i, name = r.bar.s } end
        for _j, w in ipairs(type(r.warm) == "table" and r.warm or {}) do
            if st(w) then room.warmers[#room.warmers + 1] = { id = w.i, on = w.s == "on", name = w.n } end
        end
        room.lamp = str(r.lamp)
        room.candle = str(r.candle)
        -- (one candle picker and lamp in the home: the room whose pick is a candle has them)
        if not room.lamp and room.pick and room.pick.kind == "candle" and #lamps == 1 then room.lamp = lamps[1] end
        if not room.candle and room.lamp and #candles == 1 then room.candle = candles[1] end
        m.rooms[#m.rooms + 1] = room
    end
    -- the lists
    lists = type(lists) == "table" and lists or {}
    if m.lists.perfume then
        for _i, it in ipairs(lists[m.lists.perfume] or {}) do m.bottles[#m.bottles + 1] = Scents.bottle(it) end
        table.sort(m.bottles, function(a, b) return a.name:lower() < b.name:lower() end)
    end
    for _i, kind in ipairs({ "pura", "scentsy", "candle" }) do
        local id = m.lists[kind]
        if id then
            local items = {}
            for _j, it in ipairs(lists[id] or {}) do
                if it.status ~= "completed" then items[#items + 1] = Scents.stockItem(it, kind) end
            end
            table.sort(items, function(a, b)
                if a.family ~= b.family then return a.family < b.family end
                return a.name:lower() < b.name:lower()
            end)
            m.stock[kind] = items
        end
    end
    -- (a Pura pod's picture and colour: Pura's own, from a diffuser that holds it)
    for _i, s in ipairs(m.stock.pura or {}) do
        local pp = m.pod_pictures[s.name:lower()]
        if pp then s.picture, s.color = pp.picture, pp.color end
    end
    return m
end

--- Anything to show? (a Scents plate in the House tab)
function Scents.any(m)
    if type(m) ~= "table" then return false end
    return #(m.bottles or {}) > 0 or #(m.rooms or {}) > 0 or m.day ~= nil
        or next(m.stock or {}) ~= nil
end

--- The Scents plate's lines (and the list's row), the home first: what's
--- diffusing or warming now (else the first room's pick), how many home
--- scents are running low, then what's worn today (or today's pick).
function Scents.plateLines(m, today)
    today = today or Scents.today()
    local lines = {}
    local on = {}
    for _i, room in ipairs(m.rooms or {}) do
        for _j, sl in ipairs(room.pura and room.pura.slots or {}) do if sl.on and sl.name then on[#on + 1] = sl.name end end
        for _j, w in ipairs(room.warmers or {}) do
            if w.on then on[#on + 1] = room.bar and room.bar.name or _("Scentsy"); break end
        end
    end
    if #on > 0 then lines[#lines + 1] = T(_("On: %1"), table.concat(on, ", "))
    else
        for _i, room in ipairs(m.rooms or {}) do
            if room.pick then lines[#lines + 1] = T(_("%1: %2"), room.name, room.pick.name); break end
        end
    end
    local low = 0
    for _k, items in pairs(m.stock or {}) do
        for _i, s in ipairs(items) do if Scents.lowWhy(s) then low = low + 1 end end
    end
    if low > 0 then lines[#lines + 1] = T(_("%1 running low"), low) end
    local worn
    for _i, b in ipairs(m.bottles or {}) do if not b.done and b.last == today then worn = b end end
    if worn then lines[#lines + 1] = T(_("Wearing %1"), worn.name)
    elseif m.day then lines[#lines + 1] = T(_("Wear: %1"), m.day.name) end
    return lines
end

---------------------------------------------------------------- what a tap does

--- The service calls for an action: a list of { domain, service, data }.
--- `m` the model; `what` one of: "wear", "up", "down" (b = a bottle),
--- "rate" (b, n), "finish", "restock" (b), "count" (s = a home scent, n),
--- "used" (s), "add" (kind, name, brand, family, count), "pod" (room,
--- slot: on, or off when it's the running one), "warm" (room), "lamp"
--- (room), "start" (room), "vote" (room, v = "up"/"down"), "new_wear",
--- "new_home".
function Scents.calls(m, what, a)
    a = a or {}
    local out = {}
    local function add(d, s, data) out[#out + 1] = { d, s, data } end
    local today = a.today or Scents.today()
    local b, s, room = a.b, a.s, a.room
    if what == "wear" or what == "up" or what == "down" then
        if m.scripts.fragrance_feedback then
            add("script", "turn_on", { entity_id = "script.fragrance_feedback", variables = { vote = what, scent = b.name } })
        elseif what == "wear" then
            add("todo", "update_item", { entity_id = m.lists.perfume, item = b.uid, description = Scents.setFields(b.desc, { ["Last used"] = today }) })
        else
            local key = what == "up" and "Liked" or "Disliked"
            add("todo", "update_item", { entity_id = m.lists.perfume, item = b.uid,
                description = Scents.setFields(b.desc, { [key] = tostring((what == "up" and b.liked or b.disliked) + 1) }) })
        end
    elseif what == "rate" then
        local item = b or s
        add("todo", "update_item", { entity_id = b and m.lists.perfume or m.lists[s.kind], item = item.uid,
            description = Scents.setFields(item.desc, { Stars = a.n .. "/5" }) })
    elseif what == "finish" or what == "restock" then
        add("todo", "update_item", { entity_id = m.lists.perfume, item = b.uid, status = what == "finish" and "completed" or "needs_action" })
    elseif what == "count" then
        add("todo", "update_item", { entity_id = m.lists[s.kind], item = s.uid,
            description = Scents.setFields(s.desc, { [s.count_key] = tostring(math.max(0, a.n)) }) })
    elseif what == "used" then
        local left = math.max(0, s.count - 1)
        local ch = { [s.count_key] = tostring(left), ["Last used"] = today }
        if s.has_level then ch[s.level_key] = "100%" end
        local data = { entity_id = m.lists[s.kind], item = s.uid, description = Scents.setFields(s.desc, ch) }
        if left == 0 and #s.others == 0 then data.status = "completed" end
        add("todo", "update_item", data)
    elseif what == "add" then
        local kind = a.kind
        local lines = {}
        if trim(a.brand) ~= "" then lines[#lines + 1] = "Brand: " .. trim(a.brand) end
        if kind ~= "perfume" then
            lines[#lines + 1] = "Category: " .. (trim(a.family) ~= "" and trim(a.family) or "Other")
            lines[#lines + 1] = Scents.COUNT[kind] .. ": " .. tostring(a.count or 1)
            if Scents.LEVEL[kind] then lines[#lines + 1] = Scents.LEVEL[kind] .. ": 100%" end
            lines[#lines + 1] = "Stars: unrated"
            lines[#lines + 1] = "Last used: unknown"
        end
        local data = { entity_id = m.lists[kind], item = trim(a.name) }
        if #lines > 0 then data.description = table.concat(lines, "\n") end
        add("todo", "add_item", data)
    elseif what == "pod" then
        local p = room.pura
        local slot = p.slots[a.slot]
        add("select", "select_option", { entity_id = p.id, option = slot and slot.on and "off" or ("slot_" .. a.slot) })
    elseif what == "warm" then
        local any = false
        local ids = {}
        for _i, w in ipairs(room.warmers) do ids[#ids + 1] = w.id; any = any or w.on end
        if #ids > 0 then add("switch", any and "turn_off" or "turn_on", { entity_id = ids }) end
    elseif what == "lamp" then
        if room.lamp then add("light", "toggle", { entity_id = room.lamp }) end
    elseif what == "start" then
        local p = room.pick
        if m.scripts.scent_apply_suggestion then
            add("script", "turn_on", { entity_id = "script.scent_apply_suggestion", variables = { room = room.key } })
        elseif p and p.kind == "pura" and room.pura then
            local slot = p.slot
            if not slot then
                for j, sl in ipairs(room.pura.slots) do if sl.name and sl.name:lower() == p.name:lower() then slot = j end end
            end
            if slot then add("select", "select_option", { entity_id = room.pura.id, option = "slot_" .. slot }) end
            if p.intensity and slot then add("select", "select_option", { entity_id = room.pura.id:gsub("_fragrance$", "_intensity"), option = p.intensity }) end
        elseif p and p.kind == "scentsy" then
            local ids = {}
            for _i, w in ipairs(room.warmers) do ids[#ids + 1] = w.id end
            if room.bar then add("input_select", "select_option", { entity_id = room.bar.id, option = p.name }) end
            if #ids > 0 then add("switch", "turn_on", { entity_id = ids }) end
        elseif p and p.kind == "candle" then
            if room.candle then add("input_select", "select_option", { entity_id = room.candle, option = p.name }) end
            if room.lamp then add("light", "turn_on", { entity_id = room.lamp }) end
        end
    elseif what == "vote" then
        local p = room.pick
        local list = p and m.lists[p.kind]
        if p and list and m.scripts.scent_feedback then
            add("script", "turn_on", { entity_id = "script.scent_feedback",
                variables = { scent = p.name, target_list = list, vote = a.v, room = room.name } })
        end
    elseif what == "new_wear" then
        if m.wear_refresh then add("input_button", "press", { entity_id = m.wear_refresh }) end
    elseif what == "new_home" then
        if m.home_refresh then add("input_button", "press", { entity_id = m.home_refresh }) end
    end
    return out
end

--- After a to-do change: the same change on the kept items, so the page
--- shows it before Home Assistant answers (and a second tap counts from
--- it). `items` = { [list] = { items } }.
function Scents.applyLocal(items, calls)
    for _i, c in ipairs(calls) do
        local d = c[3]
        if c[1] == "todo" and c[2] == "update_item" and type(items[d.entity_id]) == "table" then
            for _j, it in ipairs(items[d.entity_id]) do
                if it.uid == d.item then
                    if d.description then it.description = d.description end
                    if d.status then it.status = d.status end
                end
            end
        elseif c[1] == "todo" and c[2] == "add_item" and type(items[d.entity_id]) == "table" then
            table.insert(items[d.entity_id], { uid = "new:" .. d.item, summary = d.item, description = d.description, status = "needs_action" })
        end
    end
end

---------------------------------------------------------------- the client

--- Where Home Assistant serves the Fragrance Cards
--- (github.com/9retirement6irk/homeassistant_cards) when they're installed:
--- the Marketplace's (HACS) folder, its older one, and a copy put in
--- config/www by hand. Scents shows only where one of them is there.
Scents.CARD_PATHS = {
    "/hacsfiles/homeassistant_cards/fragrance-cards.js",
    "/local/community/homeassistant_cards/fragrance-cards.js",
    "/local/fragrance-cards.js",
}

--- Whether this Home Assistant has the Fragrance Cards: true, false, or
--- nil, err when it couldn't be reached.
function Scents.hasCards(client)
    for _i, path in ipairs(Scents.CARD_PATHS) do
        local res = { client:request("HEAD", path, nil, { timeouts = { 8, 15 } }) }
        local code, err = res[1], res[3]
        if code == 200 then return true end
        if err == "unreachable" then return nil, err end
    end
    return false
end

--- Fetch everything: (template answer, { [list] = items }), or nil, err
--- ("no_cards": the Fragrance Cards aren't installed there).
--- (Run in the background: gzreader_async.lua.)
function Scents.fetch(client)
    local cards, cerr = Scents.hasCards(client)
    if cards == nil then return nil, cerr end
    if not cards then return nil, "no_cards" end
    local raw, err = select(2, client:request("POST", "/api/template", { template = Scents.TEMPLATE }, { timeouts = { 8, 30 } }))
    if err then return nil, err end
    local t = raw
    if type(raw) == "string" then
        local ok, dec = pcall(JSON.decode, raw)
        t = ok and dec or nil
    end
    if type(t) ~= "table" or t.v ~= 1 then return nil, "bad_answer" end
    local ids = {}
    for _k, id in pairs(Scents.classify(t.lists)) do ids[#ids + 1] = id end
    table.sort(ids)
    local lists = {}
    if #ids > 0 then
        local res, err2 = client:ask("todo", "get_items", { entity_id = Json.list(ids), status = Json.list({ "needs_action", "completed" }) })
        if not res then return nil, err2 end
        for _i, id in ipairs(ids) do
            local r = res[id]
            lists[id] = type(r) == "table" and type(r.items) == "table" and r.items or {}
        end
    end
    return { t = t, lists = lists, at = os.time() }
end

--- Make the calls, in order: true, or nil, err (the first that failed).
function Scents.run(client, calls)
    for _i, c in ipairs(calls) do
        local ok, err = client:call(c[1], c[2], c[3])
        if not ok then return nil, err end
    end
    return true
end

---------------------------------------------------------------- kept on the Kindle

function Scents.cachePath()
    return require("datastorage"):getDataDir() .. "/cache/gzreader-scents.json"
end

function Scents.saveCache(got)
    if type(got) ~= "table" then return end
    pcall(function()
        local lfs = require("libs/libkoreader-lfs")
        local dir = Scents.cachePath():match("^(.*)/[^/]+$")
        if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
        local f = io.open(Scents.cachePath(), "wb")
        if not f then return end
        f:write(JSON.encode({ v = 1, t = got.t, lists = got.lists, at = got.at }))
        f:close()
    end)
end

function Scents.loadCache()
    local f = io.open(Scents.cachePath(), "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    local ok, data = pcall(JSON.decode, s)
    if not ok or type(data) ~= "table" or data.v ~= 1 or type(data.t) ~= "table" then return nil end
    return { t = data.t, lists = type(data.lists) == "table" and data.lists or {}, at = tonumber(data.at) }
end

function Scents.clearCache() os.remove(Scents.cachePath()) end

--- A picture on the Kindle (downloaded once): its file, or nil. The file
--- is named after the address (its last part, and a hash of all of it: two
--- shops' "image_13.png" are two pictures).
function Scents.picturePath(image)
    if not str(image) then return nil end
    image = tostring(image)
    local h = 5381
    for i = 1, #image do h = (h * 33 + image:byte(i)) % 2147483647 end
    local name = (image:match("([^/?#]+)%.%a+[^/]*$") or "picture"):gsub("[^%w%-_]", "_"):sub(1, 60)
    local ext = image:lower():match("%.(png)[^/]*$") and "png" or "jpg"
    return require("datastorage"):getDataDir() .. "/cache/gzreader-scents/" .. name .. "-" .. string.format("%x", h) .. "." .. ext
end

--- The picture's address: on Home Assistant ("/local/…") or the web.
function Scents.pictureUrl(server, image)
    image = trim(image)
    if image:match("^https?://") then return image end
    if image:sub(1, 1) == "/" and server then return server .. image end
    return nil
end

--- Download the pictures that aren't on the Kindle yet (at most `max`):
--- how many it got. (Background.)
function Scents.fetchPictures(client, images, max)
    local lfs = require("libs/libkoreader-lfs")
    local ltn12 = require("ltn12")
    local Api = require("gzreader_api")
    local got = 0
    for _i, image in ipairs(images or {}) do
        if got >= (max or 8) then break end
        local path = Scents.picturePath(image)
        local url = Scents.pictureUrl(client.store.server, image)
        if path and url and lfs.attributes(path, "mode") ~= "file" then
            local dir = path:match("^(.*)/[^/]+$")
            if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
            local part = path .. ".part"
            local fh = io.open(part, "wb")
            if fh then
                local headers = {}
                -- (Home Assistant's own address gets the token; another site doesn't)
                if url:sub(1, #client.store.server) == client.store.server then headers.Authorization = "Bearer " .. client.store.token end
                local code = Api.rawRequest("GET", url, { headers = headers, sink = ltn12.sink.file(fh), timeouts = { 10, 40 } })
                if code == 200 and (lfs.attributes(part, "size") or 0) > 0 then
                    os.rename(part, path)
                    got = got + 1
                else
                    os.remove(part)
                end
            end
        end
    end
    return got
end

return Scents
