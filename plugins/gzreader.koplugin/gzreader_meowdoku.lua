-- One cat per colour, row and column. No touching, even across a corner.
-- The same seed gives the same connected regions in hub/gzhub/meowdoku.py.
local M = {}

local function grow(n, rng)
    local cols, ids, groups = {}, {}, {}
    for i = 1, n do cols[i], ids[i], groups[i] = i, i, {} end
    for attempt = 1, 128 do
        rng.shuffle(cols)
        local ok = true
        for i = 2, n do if math.abs(cols[i] - cols[i-1]) <= 1 then ok = false; break end end
        if ok then break end
        if attempt == 128 then return end
    end
    rng.shuffle(ids)
    local cells, edges, answer = {}, {}, {}
    for i = 1, n*n do answer[i] = "." end
    local function add(i, g)
        cells[i] = tostring(g-1)
        local group = groups[g]
        group[#group+1] = { math.ceil(i/n), (i-1)%n+1 }
        if i > n then edges[#edges+1] = {i-n,g} end
        if i+n <= n*n then edges[#edges+1] = {i+n,g} end
        if i%n ~= 1 then edges[#edges+1] = {i-1,g} end
        if i%n ~= 0 then edges[#edges+1] = {i+1,g} end
    end
    for r, c in ipairs(cols) do
        local i = (r-1)*n+c
        answer[i] = "C"
        add(i, ids[r])
    end

    -- Start with just the cats. A new solution would have to put a cat on
    -- the proposed square, so fix it there and search the smallest regions first.
    local function alternative(i, g)
        local order, rows, used = {}, {}, {}
        for k, group in ipairs(groups) do if k ~= g then order[#order+1] = group end end
        table.sort(order, function(a,b) return #a < #b end)
        local col = (i-1)%n+1
        rows[math.ceil(i/n)], used[col] = col, true
        local function search(depth)
            local group = order[depth]
            if not group then return true end
            for _, square in ipairs(group) do
                local r, c = square[1], square[2]
                if not used[c] and not rows[r] and math.abs((rows[r-1] or -10)-c) > 1 and math.abs((rows[r+1] or -10)-c) > 1 then
                    rows[r], used[c] = c, true
                    if search(depth+1) then return true end
                    rows[r], used[c] = nil, nil
                end
            end
            return false
        end
        return search(1)
    end
    while #edges > 0 do
        local k = rng.pick(#edges)
        local i, g = edges[k][1], edges[k][2]
        edges[k] = edges[#edges]
        edges[#edges] = nil
        if not cells[i] and not alternative(i,g) then add(i,g) end
    end
    for i = 1, n*n do if not cells[i] then return end end
    return table.concat(cells), table.concat(answer)
end

function M.generate(n, seed)
    local random = require("gzreader_puzzles").rng
    local rng = random("meowdoku:" .. seed)
    -- A layout can leave a hole where every expansion would give two answers.
    -- Bound retries with a known good seed for each size.
    for attempt = 1, 64 do
        if attempt == 64 then rng = random("meowdoku:5") end
        local regions, answer = grow(n, rng)
        if regions then return regions, answer end
    end
    error("Meowdoku board size")
end

function M.reset(m)
    m.fill, m.lives, m.score = string.rep(".", m.n*m.n), 3, m.bank
end

function M.game(set)
    local spec = require("gzreader_gamelevel").spec("meowdoku", set.level)
    local n = spec.size
    local m = set.meowdoku
    if type(m) ~= "table" or m.n ~= n or type(m.regions) ~= "string" or #m.regions ~= n*n
            or type(m.fill) ~= "string" or #m.fill ~= n*n or type(m.answer) ~= "string" or #m.answer ~= n*n then
        local regions, answer = M.generate(n, set.day)
        m = { n=n, regions=regions, answer=answer, auto=spec.auto, stage=set.stage or 1, bank=set.bank or 0, hints=0 }
        M.reset(m)
        set.meowdoku = m
    end
    return m
end

function M.done(m)
    return type(m) == "table" and type(m.regions) == "string" and type(m.fill) == "string"
        and select(2, m.fill:gsub("C", "")) == m.n
end

-- C is a found cat, X an excluded square, x a pencil mark.
function M.move(m, name, i)
    if M.done(m) or m.lives == 0 then return end
    local fill, n = m.fill, m.n
    if name == "hint" then
        for k = 1, #fill do
            if m.answer:sub(k,k) == "C" and fill:sub(k,k) ~= "C" then i = k; break end
        end
        m.hints = m.hints + 1
    else
        if name ~= "mark" and name ~= "cat" then return end
        if not i or i < 1 or i > #fill or fill:sub(i,i):find("[XC]") then return end
    end
    local function put(k, v) fill = fill:sub(1,k-1) .. v .. fill:sub(k+1) end
    if name == "mark" then
        put(i, fill:sub(i,i) == "x" and "." or "x")
    elseif m.answer:sub(i,i) ~= "C" then
        m.lives = m.lives - 1
        put(i, "X")
    else
        put(i, "C")
        if name ~= "hint" then m.score = m.score + 25 end
        if m.auto then
            local row, col = math.ceil(i/n), (i-1)%n
            for j = 1, #fill do
                local r, c = math.ceil(j/n), (j-1)%n
                if j ~= i and (r == row or c == col or m.regions:sub(i,i) == m.regions:sub(j,j)
                        or (math.abs(r-row) == 1 and math.abs(c-col) == 1)) then put(j, "X") end
            end
        end
    end
    m.fill = fill
    return i
end

return M
