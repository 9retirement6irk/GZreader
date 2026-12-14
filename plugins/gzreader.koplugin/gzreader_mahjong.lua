--[[--
Mahjong on the game board: the one-player matching game (Mahjong
solitaire), not the four-player game.

Tiles are stacked in a layout of up to four layers. Take them off in
matching pairs. Only a free tile can be taken: one with nothing on top of
it and nothing beside it on its left or on its right, at its own layer.
Every tile of a face matches the others of that face. The four flowers
match one another, and so do the four seasons. Clear every tile to win.

Every deal can be cleared: it's made by taking pairs off the empty
layout as if playing it backwards (Mahjong.deal). Shuffle mixes up the
tiles left the same way, so a stuck game can always be finished.

The board is a grid of tile places: x (0 at the left) and y (0 at the
top), z its layer (0 at the bottom). Each layout is drawn as text, a
string a layer, "#" a tile (Mahjong.LAYOUTS).

A face: { s = suit, n }. Suits: "dots", "bamboo", "chars" (n 1-9),
"wind" (1 east, 2 south, 3 west, 4 north), "dragon" (1 red, 2 green,
3 white), "flower" and "season" (n 1-4: which picture; they match by
suit alone).

Kept in store.games.mahjong = { game = { layout, tiles = { { x, y, z,
s, n, gone } }, moves = { { a, b } }, hints, shuffles, began, over },
played, wins, clean (boards cleared without a hint, a shuffle or an
undo), layouts (the ids of the layouts cleared: { id = true }) }.
]]

local Mahjong = {}

local function Board() return require("gzreader_gameboard") end

---------------------------------------------------------------- the layouts

--- Each: id, its layers top to bottom of the list = bottom to top of the stack.
Mahjong.LAYOUTS = {
    {
        id = "pyramid",
        layers = {
            { ".######.", "########", "########", "########", "########", "########", ".######." },
            { "........", ".######.", ".######.", ".######.", ".######.", ".######.", "........" },
            { "........", "........", "..####..", "..####..", "..####..", "........", "........" },
            { "........", "........", "........", "...##...", "........", "........", "........" },
        },
    },
    {
        id = "towers",
        layers = {
            { "########", "########", "########", "###..###", "###..###", "########", "########" },
            { "##....##", "##....##", "........", "........", "........", "##....##", "##....##" },
            { "##....##", "........", "........", "........", "........", "........", "##....##" },
            { "#......#", "........", "........", "........", "........", "........", "#......#" },
        },
    },
}

function Mahjong.layout(id)
    for _i, l in ipairs(Mahjong.LAYOUTS) do if l.id == id then return l end end
    return Mahjong.LAYOUTS[1]
end

--- A layout's name, to show.
function Mahjong.layoutName(id)
    local _ = require("gettext")
    if id == "towers" then return _("Towers") end
    return _("Pyramid")
end

--- A layout's places: { { x, y, z } }, bottom layer first, each layer by rows.
function Mahjong.places(layout)
    local out = {}
    for z, rows in ipairs(layout.layers) do
        for y, row in ipairs(rows) do
            for x = 1, #row do
                if row:sub(x, x) == "#" then out[#out + 1] = { x = x - 1, y = y - 1, z = z - 1 } end
            end
        end
    end
    return out
end

--- How big a layout is: columns, rows, layers.
function Mahjong.size(layout)
    local cols, rows = 0, #layout.layers[1]
    for _i, r in ipairs(layout.layers[1]) do cols = math.max(cols, #r) end
    return cols, rows, #layout.layers
end

---------------------------------------------------------------- the faces

--- Every kind of tile that can be dealt (a "class": the tiles that match).
Mahjong.CLASSES = {}
for _i, s in ipairs({ "dots", "bamboo", "chars" }) do
    for n = 1, 9 do Mahjong.CLASSES[#Mahjong.CLASSES + 1] = { s = s, n = n } end
end
for n = 1, 4 do Mahjong.CLASSES[#Mahjong.CLASSES + 1] = { s = "wind", n = n } end
for n = 1, 3 do Mahjong.CLASSES[#Mahjong.CLASSES + 1] = { s = "dragon", n = n } end
Mahjong.CLASSES[#Mahjong.CLASSES + 1] = { s = "flower" }
Mahjong.CLASSES[#Mahjong.CLASSES + 1] = { s = "season" }

--- Do two tiles match?
function Mahjong.match(a, b)
    if a.s ~= b.s then return false end
    if a.s == "flower" or a.s == "season" then return true end
    return a.n == b.n
end

---------------------------------------------------------------- free tiles

--- A lookup of the tiles still there: key "x,y,z" → index.
local function key(x, y, z) return x .. "," .. y .. "," .. z end

local function occupied(tiles)
    local at = {}
    for i, t in ipairs(tiles) do
        if not t.gone then at[key(t.x, t.y, t.z)] = i end
    end
    return at
end

--- Is tile i free (nothing on it, and a side open)? `at`: occupied(tiles), when known.
function Mahjong.free(tiles, i, at)
    local t = tiles[i]
    if not t or t.gone then return false end
    at = at or occupied(tiles)
    if at[key(t.x, t.y, t.z + 1)] then return false end
    return not at[key(t.x - 1, t.y, t.z)] or not at[key(t.x + 1, t.y, t.z)]
end

--- The free tiles: a list of indexes.
function Mahjong.freeTiles(tiles)
    local at, out = occupied(tiles), {}
    for i, t in ipairs(tiles) do
        if not t.gone and Mahjong.free(tiles, i, at) then out[#out + 1] = i end
    end
    return out
end

--- Every pair that can be taken now: { { a, b } }.
function Mahjong.pairsNow(tiles)
    local free, out = Mahjong.freeTiles(tiles), {}
    for i = 1, #free do
        for j = i + 1, #free do
            if Mahjong.match(tiles[free[i]], tiles[free[j]]) then out[#out + 1] = { free[i], free[j] } end
        end
    end
    return out
end

--- Could the tiles left still all come off, faces aside (a stack with
--- nothing beside it can't: only its top is ever free)? Tries a few orders.
function Mahjong.clearable(tiles, rand)
    local places = {}
    for _i, t in ipairs(tiles) do
        if not t.gone then places[#places + 1] = { x = t.x, y = t.y, z = t.z } end
    end
    if #places == 0 then return true end
    for _try = 1, 6 do
        if Mahjong.order(places, rand or math.random) then return true end
    end
    return false
end

--- The plan's next pair (a, b): when the tiles left are just the plan's
--- pairs that haven't come off, the first of those is free, and taking them
--- in the plan's order clears the table (a tile only gets freer as others
--- come off). Otherwise nil.
function Mahjong.planned(tiles, plan)
    if type(plan) ~= "table" then return nil end
    local first
    for _i, p in ipairs(plan) do
        local ta, tb = tiles[p[1]], tiles[p[2]]
        if not ta or not tb then return nil end
        if (ta.gone and not tb.gone) or (tb.gone and not ta.gone) then return nil end
        if not ta.gone and not first then first = p end
    end
    if first and Mahjong.free(tiles, first[1]) and Mahjong.free(tiles, first[2]) and Mahjong.match(tiles[first[1]], tiles[first[2]]) then
        return first[1], first[2]
    end
end

--- A pair that can be taken now (a, b), or nil. Following the deal's plan
--- while the tiles left allow it (Mahjong.planned); else one that leaves
--- tiles that can still all come off when there's such a pair (higher
--- tiles first: they free more).
function Mahjong.hint(tiles, rand, plan)
    local pa, pb = Mahjong.planned(tiles, plan)
    if pa then return pa, pb end
    local list = Mahjong.pairsNow(tiles)
    if #list == 0 then return nil end
    table.sort(list, function(p, q)
        local hp, hq = tiles[p[1]].z + tiles[p[2]].z, tiles[q[1]].z + tiles[q[2]].z
        if hp ~= hq then return hp > hq end
        return p[1] < q[1] or (p[1] == q[1] and p[2] < q[2])
    end)
    for k = 1, math.min(#list, 8) do
        local p = list[k]
        tiles[p[1]].gone, tiles[p[2]].gone = true, true
        local ok = Mahjong.clearable(tiles, rand)
        tiles[p[1]].gone, tiles[p[2]].gone = nil, nil
        if ok then return p[1], p[2] end
    end
    return list[1][1], list[1][2]
end

function Mahjong.left(tiles)
    local n = 0
    for _i, t in ipairs(tiles) do if not t.gone then n = n + 1 end end
    return n
end

---------------------------------------------------------------- dealing

local function shuffle(list, rand)
    for i = #list, 2, -1 do
        local j = rand(i)
        list[i], list[j] = list[j], list[i]
    end
    return list
end

--- An order to take `places` off two by two, as play allows (each pair free
--- together, then gone): a list of { a, b } (indexes into places), or nil
--- when it got stuck (try again).
function Mahjong.order(places, rand)
    local tiles = {}
    for i, p in ipairs(places) do tiles[i] = { x = p.x, y = p.y, z = p.z } end
    local pairs_ = {}
    local left = #tiles
    while left > 0 do
        local free = Mahjong.freeTiles(tiles)
        if #free < 2 then return nil end
        shuffle(free, rand)
        local a, b = free[1], free[2]
        tiles[a].gone, tiles[b].gone = true, true
        pairs_[#pairs_ + 1] = { a, b }
        left = left - 2
    end
    return pairs_
end

--- The faces for `n_pairs` pairs: tiles of the same face come in twos, and
--- in fours where the classes run out; a list of { s, n } pairs, each a
--- pair of faces (flowers and seasons: each tile its own picture).
function Mahjong.faces(n_pairs, rand)
    local classes = {}
    for i, c in ipairs(Mahjong.CLASSES) do classes[i] = c end
    shuffle(classes, rand)
    local out = {}
    local k = 0
    while #out < n_pairs do
        k = k + 1
        local c = classes[(k - 1) % #classes + 1]
        -- two pairs of each class (all four of its tiles), a pair at a time
        for half = 1, 2 do
            if #out < n_pairs then
                if c.s == "flower" or c.s == "season" then
                    out[#out + 1] = { { s = c.s, n = half * 2 - 1 }, { s = c.s, n = half * 2 } }
                else
                    out[#out + 1] = { { s = c.s, n = c.n }, { s = c.s, n = c.n } }
                end
            end
        end
    end
    return shuffle(out, rand)
end

local function defaultRand(n) return math.random(n) end

--- A new game on layout `id` (or the next layout after the last game's):
--- the game, which can be cleared.
function Mahjong.new(id, rand)
    rand = rand or defaultRand
    local layout = Mahjong.layout(id)
    local places = Mahjong.places(layout)
    local order
    for _try = 1, 60 do
        order = Mahjong.order(places, rand)
        if order then break end
    end
    local tiles = {}
    for i, p in ipairs(places) do tiles[i] = { x = p.x, y = p.y, z = p.z } end
    local faces = Mahjong.faces(#order, rand)
    for k, pr in ipairs(order) do
        for side = 1, 2 do
            local t = tiles[pr[side]]
            t.s, t.n = faces[k][side].s, faces[k][side].n
        end
    end
    -- (the order it was made in: a way to clear it, for the hints)
    return { layout = layout.id, tiles = tiles, moves = {}, hints = 0, shuffles = 0, undos = 0, plan = order }
end

--- Mix up the tiles left so they can still all be cleared. Returns true,
--- or false when there's nothing to mix.
function Mahjong.shuffle(g, rand)
    rand = rand or defaultRand
    local idx, places = {}, {}
    for i, t in ipairs(g.tiles) do
        if not t.gone then idx[#idx + 1] = i; places[#places + 1] = { x = t.x, y = t.y, z = t.z } end
    end
    if #idx < 2 then return false end
    local order
    for _try = 1, 60 do
        order = Mahjong.order(places, rand)
        if order then break end
    end
    if not order then return false end
    -- the faces left, in matching pairs
    local by, pairs_ = {}, {}
    for _i, i in ipairs(idx) do
        local t = g.tiles[i]
        local c = (t.s == "flower" or t.s == "season") and t.s or (t.s .. t.n)
        by[c] = by[c] or {}
        local list = by[c]
        list[#list + 1] = { s = t.s, n = t.n }
        if #list == 2 then pairs_[#pairs_ + 1] = { list[1], list[2] }; by[c] = nil end
    end
    shuffle(pairs_, rand)
    g.plan = {}
    for k, pr in ipairs(order) do
        g.plan[k] = { idx[pr[1]], idx[pr[2]] }
        for side = 1, 2 do
            local t = g.tiles[idx[pr[side]]]
            local f = pairs_[k] and pairs_[k][side]
            if f then t.s, t.n = f.s, f.n end
        end
    end
    g.shuffles = (g.shuffles or 0) + 1
    return true
end

---------------------------------------------------------------- playing

--- Take tiles a and b. Returns true, or nil and why ("gone", "same",
--- "blocked", "different").
function Mahjong.take(g, a, b)
    local ta, tb = g.tiles[a], g.tiles[b]
    if not ta or not tb or ta.gone or tb.gone then return nil, "gone" end
    if a == b then return nil, "same" end
    local at = occupied(g.tiles)
    if not Mahjong.free(g.tiles, a, at) or not Mahjong.free(g.tiles, b, at) then return nil, "blocked" end
    if not Mahjong.match(ta, tb) then return nil, "different" end
    ta.gone, tb.gone = true, true
    g.moves[#g.moves + 1] = { a, b }
    if Mahjong.left(g.tiles) == 0 then g.over = true end
    return true
end

--- Put the last pair taken back. Returns true, or false when there's none.
function Mahjong.undo(g)
    local m = table.remove(g.moves)
    if not m then return false end
    g.tiles[m[1]].gone, g.tiles[m[2]].gone = nil, nil
    g.over = nil
    g.undos = (g.undos or 0) + 1
    return true
end

--- Is there no pair to take (and tiles left)?
function Mahjong.stuck(g)
    return not g.over and Mahjong.left(g.tiles) > 0 and #Mahjong.pairsNow(g.tiles) == 0
end

function Mahjong.begun(g) return #(g.moves or {}) > 0 end

---------------------------------------------------------------- the game kept

local function valid(g)
    if type(g) ~= "table" or type(g.tiles) ~= "table" or #g.tiles < 2 or type(g.moves) ~= "table" then return false end
    for _i, t in ipairs(g.tiles) do
        if type(t) ~= "table" or type(t.x) ~= "number" or type(t.y) ~= "number" or type(t.z) ~= "number" or type(t.s) ~= "string" then return false end
    end
    return true
end

--- The game being played (a new one when there's none): the kept table, its game.
function Mahjong.state(plugin)
    local games = Board().store(plugin)
    local m = games.mahjong
    if not (type(m) == "table" and valid(m.game)) then
        m = type(m) == "table" and m or {}
        m.game = nil
        games.mahjong = m
        Mahjong.deal(plugin)
    end
    return games.mahjong, games.mahjong.game
end

--- A new game: on layout `id`, or the one after the last game's. Returns the kept table and the game.
function Mahjong.deal(plugin, id, rand)
    local games = Board().store(plugin)
    local m = type(games.mahjong) == "table" and games.mahjong or {}
    games.mahjong = m
    if not id then
        local last = type(m.game) == "table" and m.game.layout or nil
        id = Mahjong.LAYOUTS[1].id
        for i, l in ipairs(Mahjong.LAYOUTS) do
            if l.id == last then id = Mahjong.LAYOUTS[i % #Mahjong.LAYOUTS + 1].id end
        end
    end
    m.played = (tonumber(m.played) or 0) + 1
    m.game = Mahjong.new(id, rand)
    m.recorded = nil
    plugin:save()
    return m, m.game
end

--- Take a pair in the kept game. Returns { over, unlocked (achievements,
--- when the board is cleared) }, or nil and why (Mahjong.take's).
function Mahjong.play(plugin, a, b, now)
    local m, g = Mahjong.state(plugin)
    if g.over then return nil, "over" end
    g.began = g.began or now or os.time()
    local ok, why = Mahjong.take(g, a, b)
    if not ok then return nil, why end
    local out = { over = g.over }
    if g.over and not m.recorded then
        m.recorded = true
        m.wins = (tonumber(m.wins) or 0) + 1
        local clean = (g.hints or 0) == 0 and (g.shuffles or 0) == 0 and (g.undos or 0) == 0
        if clean then m.clean = (tonumber(m.clean) or 0) + 1 end
        m.layouts = type(m.layouts) == "table" and m.layouts or {}
        m.layouts[g.layout] = true
        local stats = Board().store(plugin).stats
        if clean then stats.mahjong_clean = (stats.mahjong_clean or 0) + 1 end
        local n = 0
        for _id in pairs(m.layouts) do n = n + 1 end
        stats.mahjong_layouts = n
        out.unlocked = Board().record(plugin, { kind = "mahjong", set = { title = Mahjong.layoutName(g.layout) }, began = g.began, helped = not clean or nil }, now)
        plugin:save()
    elseif plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return out
end

--- A hint in the kept game: a pair (a, b), or nil (none: shuffle).
function Mahjong.giveHint(plugin)
    local g = select(2, Mahjong.state(plugin))
    local a, b = Mahjong.hint(g.tiles, nil, g.plan)
    if a then g.hints = (g.hints or 0) + 1 end
    return a, b
end

return Mahjong
