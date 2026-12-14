--[[--
BookOrbit's story guide files (.storyguide): reading one, finding your place in it, and what it
says up to there. Written from BookOrbit's published description of the format
(docs/STORY_GUIDE_FILE.md, format 1, fold 1); none of BookOrbit's code is here.

- The file: gzipped (or plain) JSON. `minReader` above 1 is refused, as are files over 16 MB
  unpacked.
- Places in a guide are **spots**: indexes into `text.spots`, each a position counted in
  letters. Letters are the book's letters and numbers, decomposed (NFKD) and in lower case
  (gzreader_guidefold.lua holds the table), so line breaks, quotes and accents don't count.
- Your place: the letters of the book up to your page, counted the same way. The letters just
  before your page are matched to the spots' hashes too, so a copy whose text differs a
  little still lands right.
- What's shown at a spot: an entity once one of its names has been reached, its latest line,
  ties from their first quote, and the summaries passed; the guide's fixes applied (rename,
  hide, kind, line, line-hide, tie-hide; others are left out).
]]

local bit = require("bit")

local F = { MAX_UNPACKED = 16 * 1024 * 1024, READER = 1, SPOT_LETTERS = 24, LIST_MAX = 60, ALSO_MAX = 40 }

---------------------------------------------------------------- letters

local fold_starts, fold_kinds, fold_a, fold_b
local fold_cache = {}

local function unpack_table()
    if fold_starts then return end
    local raw = require("gzreader_b64").decode((require("gzreader_guidefold"):gsub("%s", "")))
    local i, n = 1, #raw
    local function byte()
        local b = raw:byte(i)
        i = i + 1
        return b
    end
    local function varint()
        local v, mul = 0, 1
        while true do
            local b = byte()
            v = v + (b % 128) * mul
            if b < 128 then return v end
            mul = mul * 128
        end
    end
    local function zz()
        local v = varint()
        return v % 2 == 0 and v / 2 or -(v + 1) / 2
    end
    local function st()
        local skip = byte() == 0
        local d = zz()
        return not skip and d or false
    end
    fold_starts, fold_kinds, fold_a, fold_b = {}, {}, {}, {}
    local prev, k = 0, 0
    while i <= n do
        k = k + 1
        prev = prev + varint()
        fold_starts[k] = prev
        local kind = byte()
        fold_kinds[k] = kind
        if kind == 1 then
            fold_a[k] = zz()
        elseif kind == 2 then
            fold_a[k] = st()
            fold_b[k] = st()
        elseif kind == 3 then
            local list = {}
            for j = 1, byte() do list[j] = varint() end
            fold_a[k] = list
        end
    end
end

--- A code point's letters: nil (not a letter or number), one number, or a list. Pure.
function F.foldCode(cp)
    if cp < 128 then
        if cp >= 97 and cp <= 122 or cp >= 48 and cp <= 57 then return cp end
        if cp >= 65 and cp <= 90 then return cp + 32 end
        return nil
    end
    local got = fold_cache[cp]
    if got ~= nil then return got or nil end
    if cp >= 0xAC00 and cp <= 0xD7A3 then -- (Hangul syllables: worked out, as NFKD does)
        local s = cp - 0xAC00
        local t = s % 28
        got = { 0x1100 + math.floor(s / 588), 0x1161 + math.floor((s % 588) / 28) }
        if t > 0 then got[3] = 0x11A7 + t end
    else
        unpack_table()
        local lo, hi = 1, #fold_starts
        while lo < hi do
            local mid = math.floor((lo + hi + 1) / 2)
            if fold_starts[mid] <= cp then lo = mid else hi = mid - 1 end
        end
        local kind = fold_kinds[lo]
        if kind == 0 then
            got = false
        elseif kind == 1 then
            got = (cp + fold_a[lo]) % 65536
        elseif kind == 2 then
            local d = (cp - fold_starts[lo]) % 2 == 0 and fold_a[lo] or fold_b[lo]
            got = d and (cp + d) % 65536 or false
        else
            got = fold_a[lo]
        end
    end
    fold_cache[cp] = got
    return got or nil
end

-- Calls each(letter) for the letters of UTF-8 `text`, in order.
local function each_letter(text, each)
    local i, n = 1, #text
    while i <= n do
        local c = text:byte(i)
        local cp, len
        if c < 0x80 then cp, len = c, 1
        elseif c >= 0xF0 then cp, len = c % 8, 4
        elseif c >= 0xE0 then cp, len = c % 16, 3
        elseif c >= 0xC0 then cp, len = c % 32, 2
        else cp, len = nil, 1 end -- (a stray continuation byte)
        if cp and len > 1 then
            for j = 1, len - 1 do
                local cc = text:byte(i + j)
                if not cc or cc < 0x80 or cc >= 0xC0 then cp, len = nil, j; break end
                cp = cp * 64 + cc % 64
            end
        end
        if cp then
            local f = F.foldCode(cp)
            if type(f) == "number" then each(f)
            elseif f then for _k, x in ipairs(f) do each(x) end end
        end
        i = i + len
    end
end

--- How many letters `text` has. Pure.
function F.count(text)
    local n = 0
    local i, len = 1, #text
    -- (plain ASCII, most of a book, without a call per letter)
    while i <= len do
        local j = text:find("[\128-\255]", i)
        local stop = j and j - 1 or len
        if stop >= i then
            local chunk = text:sub(i, stop)
            local letters = select(2, chunk:gsub("%w", ""))
            n = n + letters
        end
        if not j then break end
        local k = j
        while k <= len and text:byte(k) >= 0x80 do k = k + 1 end
        each_letter(text:sub(j, k - 1), function() n = n + 1 end)
        i = k
    end
    return n
end

--- The letters of `text`, as a list of numbers. Pure.
function F.letters(text)
    local out = {}
    each_letter(text, function(x) out[#out + 1] = x end)
    return out
end

---------------------------------------------------------------- hashes

local TWO32 = 4294967296

local function u32(x) return x % TWO32 end
local function mul(a, b) -- (unsigned 32-bit, without losing bits in a double)
    local al, ah = a % 65536, math.floor(a / 65536)
    return (al * b + ((ah * b) % 65536) * 65536) % TWO32
end
local function xor(a, b) return u32(bit.bxor(a, b)) end
local function shr(a, n) return u32(bit.rshift(a, n)) end

local function mix(h)
    h = xor(h, shr(h, 16))
    h = mul(h, 0x85ebca6b)
    h = xor(h, shr(h, 13))
    h = mul(h, 0xc2b2ae35)
    return xor(h, shr(h, 16))
end
F.mix = mix

--- The spot hash of letters[from .. from + 23] (24 bits). Pure.
function F.spotHash(letters, from)
    local h = 0x811c9dc5
    for i = from, from + F.SPOT_LETTERS - 1 do h = mul(xor(h, letters[i]), 0x01000193) end
    return mix(h) % 0x1000000
end

---------------------------------------------------------------- the file

--- The guide in `raw` (the file's bytes), or nil, why. Pure.
function F.decode(raw)
    if type(raw) ~= "string" or raw == "" then return nil, "empty" end
    if raw:byte(1) == 0x1f and raw:byte(2) == 0x8b then
        local data, err = require("gzreader_gzip").inflate(raw, F.MAX_UNPACKED)
        if not data then return nil, "unpack: " .. tostring(err) end
        raw = data
    end
    local ok, g = pcall(require("gzreader_json").decode, raw)
    if not ok or type(g) ~= "table" or g.format ~= "bookorbit-story-guide" then return nil, "not a story guide" end
    if (tonumber(g.minReader) or 1) > F.READER then return nil, "a newer kind of guide" end
    if type(g.guide) ~= "table" or type(g.text) ~= "table" or type(g.text.spots) ~= "string" then return nil, "incomplete" end
    if (tonumber(g.text.fold) or 1) ~= 1 then return nil, "letters counted another way" end
    return g
end

local function varints(raw)
    local i = 1
    local function varint()
        local v, m = 0, 1
        while true do
            local b = raw:byte(i)
            if not b then return nil end
            i = i + 1
            v = v + (b % 128) * m
            if b < 128 then return v end
            m = m * 128
        end
    end
    return varint, function() return i end, function(n) i = i + n end
end

--- The spots: { pos = { letter… }, after = { hash… } }, 1-based (spot n is index n + 1). Pure.
function F.spots(g)
    if g._spots then return g._spots end
    local raw = require("gzreader_b64").decode(g.text.spots) or ""
    local pos, after = {}, {}
    local varint, at, skip = varints(raw)
    local p = 0
    while at() <= #raw do
        local d = varint()
        if not d or not varint() then break end
        p = p + d
        local i = at()
        local b1, b2, b3 = raw:byte(i, i + 2)
        if not b3 then break end
        pos[#pos + 1] = p
        after[#after + 1] = b1 * 65536 + b2 * 256 + b3
        skip(7)
    end
    g._spots = { pos = pos, after = after }
    return g._spots
end

--- The spot (0-based) at letter `letter`: the last one that starts at or before it. Pure.
function F.spotAt(g, letter)
    local pos = F.spots(g).pos
    if #pos == 0 or letter < pos[1] then return -1 end
    local lo, hi = 1, #pos
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        if pos[mid] <= letter then lo = mid else hi = mid - 1 end
    end
    return lo - 1
end

--- Where `before` letters into your copy is in the guide's count: the same when the texts
--- agree; else found again by the spots' hashes among `tail` (the letters just before your
--- place) near there. Pure.
function F.locate(g, before, tail)
    local sp = F.spots(g)
    tail = tail or {}
    local n = #tail
    if n < F.SPOT_LETTERS then return before, false end
    local by = {}
    for i = 1, #sp.after do
        local h = sp.after[i]
        if h ~= 0 then
            local list = by[h]
            if not list then list = {}; by[h] = list end
            list[#list + 1] = i
        end
    end
    local window = math.max(2000, math.floor((tonumber(g.book and g.book.letters) or before) * 0.05))
    local best, best_off
    for i = n - F.SPOT_LETTERS + 1, 1, -1 do
        local list = by[F.spotHash(tail, i)]
        if list then
            local back = n - i + 1 -- (letters from that spot to your place)
            for _k, s in ipairs(list) do
                local guess = sp.pos[s] + back
                local off = math.abs(guess - before)
                if off <= window and (not best or off < best_off) then best, best_off = guess, off end
            end
            if best then return best, true end
        end
    end
    return before, false
end

---------------------------------------------------------------- what it says

local GROUPS = { character = "people", place = "places", group = "groups", event = "events" }
local KIND_OF = { person = "character", place = "place", term = "idea" }

local function names_of(t)
    local out = {}
    for _i, n in ipairs(type(t.names) == "table" and t.names or {}) do
        if type(n) == "table" and type(n.text) == "string" then out[#out + 1] = n.text:lower() end
    end
    if type(t.name) == "string" then out[#out + 1] = t.name:lower() end
    return out
end

-- The fixes for everyone, on a copy of the entities and ties.
local function apply_fixes(g, ents, ties)
    local by_key, by_name = {}, {}
    local function index(e, parent)
        by_key[e.key] = e
        for _i, nm in ipairs(names_of(e)) do by_name[nm] = by_name[nm] or e end
        e._parent = parent
    end
    for _i, e in ipairs(ents) do
        index(e)
        for _j, jn in ipairs(e.joins) do index(jn, e) end
    end
    local function find(target)
        if type(target) ~= "table" then return nil end
        if target.key and by_key[target.key] then return by_key[target.key] end
        for _i, nm in ipairs(type(target.names) == "table" and target.names or {}) do
            if by_name[tostring(nm):lower()] then return by_name[tostring(nm):lower()] end
        end
    end
    local tie_by = {}
    for _i, t in ipairs(ties) do tie_by[t.key] = t end
    local applied, skipped = 0, 0
    for _i, fx in ipairs(type(g.fixes) == "table" and g.fixes or {}) do
        local data = type(fx.data) == "table" and fx.data or {}
        local kind = fx.kind
        if kind == "tie-hide" then
            local t = fx.target and tie_by[fx.target.key]
            if t then t.hidden = true; applied = applied + 1 else skipped = skipped + 1 end
        else
            local e = find(fx.target)
            if not e then
                skipped = skipped + 1
            elseif kind == "rename" and type(data.name) == "string" then
                e.name = data.name; e.renamed = true; applied = applied + 1
            elseif kind == "hide" then
                e.hidden = true; applied = applied + 1
            elseif (kind == "kind" or kind == "guide-kind") and type(data.kind) == "string" then
                e.kind = KIND_OF[data.kind] or data.kind; applied = applied + 1
            elseif kind == "line" and type(data.text) == "string" then
                local through = tonumber(data.through)
                if through then
                    for _j, l in ipairs(e.lines) do if l.through == through then l.text = data.text end end
                else
                    local from = fx.from == "start" and 0 or fx.from == "end" and math.huge or tonumber(fx.from) or 0
                    e.lines[#e.lines + 1] = { through = from, text = data.text }
                    table.sort(e.lines, function(a, b) return a.through < b.through end)
                end
                applied = applied + 1
            elseif kind == "line-hide" and tonumber(data.through) then
                for j = #e.lines, 1, -1 do if e.lines[j].through == tonumber(data.through) then table.remove(e.lines, j) end end
                applied = applied + 1
            else
                skipped = skipped + 1
            end
        end
    end
    return applied, skipped
end

local function copy_entity(e)
    local out = { key = tostring(e.key or ""), name = type(e.name) == "string" and e.name or "?", kind = e.kind, names = {}, lines = {}, profiles = {}, joins = {},
        at = tonumber(e.at) }
    for _i, n in ipairs(type(e.names) == "table" and e.names or {}) do
        if type(n) == "table" and type(n.text) == "string" and tonumber(n.at) then out.names[#out.names + 1] = { text = n.text, at = tonumber(n.at) } end
    end
    for _i, which in ipairs({ "lines", "profiles" }) do
        for _j, l in ipairs(type(e[which]) == "table" and e[which] or {}) do
            if type(l) == "table" and type(l.text) == "string" and tonumber(l.through) then out[which][#out[which] + 1] = { text = l.text, through = tonumber(l.through) } end
        end
        table.sort(out[which], function(a, b) return a.through < b.through end)
    end
    for _i, jn in ipairs(type(e.joins) == "table" and e.joins or {}) do
        if type(jn) == "table" then out.joins[#out.joins + 1] = copy_entity(jn) end
    end
    return out
end

local function first_seen(names, spot)
    local first
    for _i, n in ipairs(names) do if n.at <= spot and (not first or n.at < first.at) then first = n end end
    return first
end

local function last_upto(list, spot)
    local got
    for _i, l in ipairs(list) do if l.through <= spot then got = l end end
    return got
end

--- What the guide says up to spot `spot`: { people, places, groups, events, terms = { { name,
--- line, profile, first, weight } }, also = { group = { names without a line } }, ties = { text },
--- summaries = { { title, text } }, fixes = { applied, skipped } }. Pure.
function F.view(g, spot)
    local ents, ties = {}, {}
    for _i, e in ipairs(type(g.guide.entities) == "table" and g.guide.entities or {}) do
        if type(e) == "table" and e.key then ents[#ents + 1] = copy_entity(e) end
    end
    for _i, t in ipairs(type(g.guide.ties) == "table" and g.guide.ties or {}) do
        if type(t) == "table" and t.a and t.b then
            ties[#ties + 1] = { key = tostring(t.key or (tostring(t.a) .. "|" .. tostring(t.type) .. "|" .. tostring(t.b))), a = tostring(t.a),
                b = tostring(t.b), label = type(t.label) == "string" and t.label or tostring(t.type or "and"),
                first = type(t.quotes) == "table" and tonumber(t.quotes[1]) or nil }
        end
    end
    local applied, skipped = apply_fixes(g, ents, ties)
    -- the entries at this spot: an entity, and each join before its spot as one of its own
    local entries, name_of = {}, {}
    local function entry(e, extra_names, extra_lines, extra_profiles)
        local names, lines, profiles = {}, {}, {}
        for _i, n in ipairs(e.names) do names[#names + 1] = n end
        for _i, n in ipairs(extra_names or {}) do names[#names + 1] = n end
        for _i, l in ipairs(e.lines) do lines[#lines + 1] = l end
        for _i, l in ipairs(extra_lines or {}) do lines[#lines + 1] = l end
        for _i, l in ipairs(e.profiles) do profiles[#profiles + 1] = l end
        for _i, l in ipairs(extra_profiles or {}) do profiles[#profiles + 1] = l end
        table.sort(lines, function(a, b) return a.through < b.through end)
        table.sort(profiles, function(a, b) return a.through < b.through end)
        local first = first_seen(names, spot)
        if not first or e.hidden then return nil end
        -- (its own name once the book has used it, or one the book has; a renamed one as renamed)
        local shown = first.text
        if e.renamed then shown = e.name else
            for _i, n in ipairs(names) do if n.at <= spot and n.text == e.name then shown = e.name end end
        end
        local line, profile = last_upto(lines, spot), last_upto(profiles, spot)
        local seen_names, seen_lines = 0, 0
        for _i, n in ipairs(names) do if n.at <= spot then seen_names = seen_names + 1 end end
        for _i, l in ipairs(lines) do if l.through <= spot then seen_lines = seen_lines + 1 end end
        return { name = shown, line = line and line.text or nil, profile = profile and profile.text or nil, first = first.at,
            weight = seen_lines + seen_names, kind = e.kind }
    end
    for _i, e in ipairs(ents) do
        local extra_names, extra_lines, extra_profiles = {}, {}, {}
        for _j, jn in ipairs(e.joins) do
            local at = tonumber(jn.at) or 0
            if spot < at then
                local own = entry(jn)
                if own then
                    own.kind = e.kind
                    entries[#entries + 1] = own
                    name_of[jn.key] = own
                end
            elseif not jn.hidden then
                for _k, n in ipairs(jn.names) do extra_names[#extra_names + 1] = n end
                for _k, l in ipairs(jn.lines) do extra_lines[#extra_lines + 1] = l end
                for _k, l in ipairs(jn.profiles) do extra_profiles[#extra_profiles + 1] = l end
            end
        end
        local main = entry(e, extra_names, extra_lines, extra_profiles)
        if main then
            entries[#entries + 1] = main
            name_of[e.key] = main
            for _j, jn in ipairs(e.joins) do if spot >= (tonumber(jn.at) or 0) then name_of[jn.key] = main end end
        end
    end
    -- the ties from their first quote, between entries that are there
    local out_ties = {}
    for _i, t in ipairs(ties) do
        local a, b = name_of[t.a], name_of[t.b]
        if not t.hidden and t.first and t.first <= spot and a and b and a ~= b then
            out_ties[#out_ties + 1] = a.name .. " " .. t.label .. " " .. b.name
            a.weight, b.weight = a.weight + 2, b.weight + 2
        end
    end
    local view = { people = {}, places = {}, groups = {}, events = {}, terms = {}, also = {}, ties = out_ties, summaries = {},
        fixes = { applied = applied, skipped = skipped } }
    for _i, e in ipairs(entries) do
        local group = GROUPS[e.kind] or "terms"
        if e.line or e.profile then
            local list = view[group]
            list[#list + 1] = e
        else
            view.also[group] = view.also[group] or {}
            table.insert(view.also[group], e)
        end
    end
    local function order(a, b)
        if a.weight ~= b.weight then return a.weight > b.weight end
        if a.first ~= b.first then return a.first < b.first end
        return a.name < b.name
    end
    for _i, group in ipairs({ "people", "places", "groups", "events", "terms" }) do
        table.sort(view[group], order)
        if view.also[group] then table.sort(view.also[group], order) end
    end
    -- the summaries passed, each with its chapter's title
    local sp = F.spots(g)
    local chapters = type(g.text.chapters) == "table" and g.text.chapters or {}
    for _i, s in ipairs(type(g.guide.summaries) == "table" and g.guide.summaries or {}) do
        local through = type(s) == "table" and tonumber(s.through)
        if through and through <= spot and type(s.text) == "string" then
            local letter = sp.pos[through + 1]
            local title
            for _j, c in ipairs(chapters) do
                if letter and type(c) == "table" and tonumber(c.from) and tonumber(c.to) and letter >= c.from and letter < c.to then
                    title = type(c.title) == "string" and c.title ~= "" and c.title or nil
                end
            end
            view.summaries[#view.summaries + 1] = { title = title, text = s.text, through = through }
        end
    end
    table.sort(view.summaries, function(a, b) return a.through < b.through end)
    return view
end

--- The guide as the window's text: up to where, People, Places, Groups, Events, Terms, how
--- they're tied, then what's happened so far. Pure.
function F.render(view, where, about)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local out = {}
    if where then out[#out + 1] = where .. "\n" end
    local function section(title, group)
        local list, also = view[group], view.also[group] or {}
        if #list == 0 and #also == 0 then return end
        out[#out + 1] = title
        for i, e in ipairs(list) do
            if i > F.LIST_MAX then
                out[#out + 1] = T(_("…and %1 more"), #list - F.LIST_MAX)
                break
            end
            out[#out + 1] = "\u{2022} " .. e.name .. " \u{2014} " .. (e.line or e.profile)
        end
        if #also > 0 then
            local names = {}
            for i, e in ipairs(also) do
                if i > F.ALSO_MAX then names[#names + 1] = T(_("and %1 more"), #also - F.ALSO_MAX); break end
                names[#names + 1] = e.name
            end
            out[#out + 1] = T(_("Also: %1"), table.concat(names, ", "))
        end
        out[#out + 1] = ""
    end
    section(_("People"), "people")
    section(_("Places"), "places")
    section(_("Groups"), "groups")
    section(_("Events"), "events")
    section(_("Terms"), "terms")
    if #view.ties > 0 then
        out[#out + 1] = _("How they're tied")
        for i, t in ipairs(view.ties) do
            if i > F.LIST_MAX then out[#out + 1] = T(_("…and %1 more"), #view.ties - F.LIST_MAX); break end
            out[#out + 1] = "\u{2022} " .. t
        end
        out[#out + 1] = ""
    end
    if #view.summaries > 0 then
        out[#out + 1] = _("So far")
        for _i, s in ipairs(view.summaries) do out[#out + 1] = (s.title and (s.title .. ": ") or "") .. s.text .. "\n" end
    end
    if #out == (where and 1 or 0) then out[#out + 1] = _("Nothing in the guide yet: read on a little.") .. "\n" end
    out[#out + 1] = about
    return table.concat(out, "\n")
end

return F
