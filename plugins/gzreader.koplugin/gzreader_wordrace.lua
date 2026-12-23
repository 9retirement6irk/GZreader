-- A stroke yields two zero-based letter positions. The game still decides
-- whether the word exists and who claimed it first.
local Race = {}
local Puzzle = require("gzreader_puzzlescreen")

-- The hub never reveals where unclaimed words are. Read just the letters
-- inside the loop in all eight directions and use the solo tie rule.
local function loop(r, path)
    local b, listed, inside = r.board, {}, {}
    for _, w in ipairs(r.words or {}) do listed[w.word] = true end
    for i = 0, b.n*b.n-1 do
        inside[i] = Puzzle.insidePath(path, b.x+(i%b.n+0.5)*b.cell, b.y+(math.floor(i/b.n)+0.5)*b.cell)
    end
    local words = {}
    for i = 0, b.n*b.n-1 do
        if inside[i] then
            for dy = -1, 1 do
                for dx = -1, 1 do
                    if dx ~= 0 or dy ~= 0 then
                        local j, x, word = i, i%b.n, ""
                        while x >= 0 and x < b.n and inside[j] do
                            word = word .. r.grid:sub(j+1,j+1)
                            if listed[word] and (i < j or word ~= word:reverse()) then
                                words[#words+1] = {word=word, x=i%b.n+1, y=math.floor(i/b.n)+1, dx=dx, dy=dy, pair={i,j}}
                            end
                            j, x = j+dy*b.n+dx, x+dx
                        end
                    end
                end
            end
        end
    end
    local w = words[Puzzle.circledWord(path, words, b)]
    return w and w.pair or {}
end

function Race.stroke(r, path)
    if r.words and Puzzle.isLoop(path) then return loop(r, path) end
    local b, a, z = r.board, path[1], path[#path]
    local function cell(v, origin) return math.floor((v-origin)/b.cell)+1 end
    local x, y = cell(a[1], b.x), cell(a[2], b.y)
    if x < 1 or x > b.n or y < 1 or y > b.n then return end
    local function clamp(v) return math.max(1, math.min(b.n, v)) end
    local ex, ey = Puzzle.snap(x, y, clamp(cell(z[1],b.x)), clamp(cell(z[2],b.y)), b.n)
    return {(y-1)*b.n+x-1, (ey-1)*b.n+ex-1}
end

return Race
