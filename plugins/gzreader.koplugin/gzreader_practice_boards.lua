local B = {}

local function matrix(rows, cols)
    local t = {}
    for y = 1, rows do
        t[y] = {}
        for x = 1, cols do t[y][x] = {} end
    end
    return t
end

local function cell(t, y, x) return t[y] and t[y][x] end
local function owner(t, y, x) local c = cell(t, y, x); return c and c.p end

function B.fourinarow(P, s, act)
    if act == "init" then s.board, s.count = matrix(6, 7), 0 end
    local t = s.board
    local function drop(x, p, try)
        local y = 6
        while y > 0 and t[y][x].p do y = y - 1 end
        if y == 0 then return -1 end
        local best = 1
        for _, d in ipairs({ {0,1}, {1,0}, {1,1}, {1,-1} }) do
            local n = 1
            for step = -1, 1, 2 do
                local r, c = y, x
                repeat
                    r, c = r + step*d[1], c + step*d[2]
                    if owner(t, r, c) ~= p then break end
                    n = n + 1
                until n == 7
            end
            best = math.max(best, n)
        end
        if not try then
            t[y][x].p, s.count = p, s.count + 1
            if best >= 4 then P.finish(s, 1-p, p) elseif s.count == 42 then P.finish(s, 0, 0) end
        end
        return best
    end
    local x = act and tonumber(act:match("^drop:(%d)$"))
    if x and t[1][x] and drop(x, 0) > 0 and not s.over then
        local top, col = -1
        for i = 1, 7 do
            local win, block = drop(i, 1, true), drop(i, 0, true)
            local value = win >= 4 and 100 or block >= 4 and 80 or win * 5 - math.abs(i-4)
            if value > top then top, col = value, i end
        end
        drop(col, 1)
    end
    local cols = P.array(7, function(i) return not s.over and not t[1][i].p and "drop:" .. i or false end)
    return P.view(s, "Choose a column", "Make a line of four horizontally, vertically or diagonally.",
        { { type="grid", id="frame", look="holes", cols=7, rows=6, cells=t, col_acts=cols, mine=0 } })
end

local function moves(t, p, forced)
    local jumps, steps = {}, {}
    for y, row in ipairs(t) do
        for x, c in ipairs(row) do
            if c.p == p and (not forced or forced == 10*y+x) then
                for dy = -1, 1, 2 do
                    if c.k or dy == 2*p-1 then
                        for dx = -1, 1, 2 do
                            local dest = cell(t, y+dy, x+dx)
                            local land = cell(t, y+2*dy, x+2*dx)
                            if dest and not dest.p then steps[#steps+1] = {y,x,y+dy,x+dx}
                            elseif dest and dest.p == 1-p and land and not land.p then
                                jumps[#jumps+1] = {y,x,y+2*dy,x+2*dx,true}
                            end
                        end
                    end
                end
            end
        end
    end
    return (#jumps > 0 or forced) and jumps or steps
end

local function move(t, m)
    local y,x,r,c,jump = unpack(m)
    local piece = t[y][x]
    t[y][x], t[r][c] = {}, piece
    if jump then t[(y+r)/2][(x+c)/2] = {} end
    if not piece.k and (r == 1 or r == 8) then piece.k = true; return end
    if jump and #moves(t, piece.p, 10*r+c) > 0 then return 10*r+c end
end

function B.checkers(P, s, act)
    if act == "init" then
        s.board, s.quiet = matrix(8,8), 0
        for y, row in ipairs(s.board) do
            for x, c in ipairs(row) do
                if (x+y)%2 == 1 and (y < 4 or y > 5) then c.p = y < 4 and 1 or 0 end
            end
        end
    end
    local t = s.board
    local n = act and tonumber(act:match("^move:(%d+)$"))
    local chosen = n and moves(t,0,s.forced)[n]
    if chosen then
        s.forced = move(t, chosen)
        s.quiet = chosen[5] and 0 or s.quiet+1
        if not s.forced then
            local replies = moves(t,1)
            if #replies == 0 then P.finish(s,1,0) end
            while #replies > 0 do
                local reply = P.pick(replies)
                local chain = move(t,reply)
                if reply[5] then s.quiet = 0 end
                if not chain then break end
                replies = moves(t,1,chain)
            end
            if #moves(t,0) == 0 then P.finish(s,0,1) elseif s.quiet >= 40 then P.finish(s,0,0) end
        end
    end
    local cells = matrix(8,8)
    for y,row in ipairs(t) do for x,c in ipairs(row) do cells[y][x] = {p=c.p,k=c.k,to={}} end end
    local options = moves(t,0,s.forced)
    if not s.over then
        for i,m in ipairs(options) do
            local to = cells[m[1]][m[2]].to
            to[#to+1] = { r=m[3]-1, c=m[4]-1, act="move:"..i, x=m[5] }
        end
    end
    return P.view(s, options[1] and options[1][5] and "Jump a piece" or "Choose a piece, then a destination",
        "Move diagonally forward. Jumps are compulsory. Kings move both ways. No capture for 40 rounds is a draw.",
        { { type="board", id="board", cols=8, rows=8, cells=cells, shade=1, mine=0 } })
end

function B.dotsandboxes(P,s,act)
    if act == "init" then s.h, s.v, s.boxes = matrix(6,5), matrix(5,6), matrix(5,5) end
    local function lines(y,x)
        local out = {}
        for _, e in ipairs({s.h[y][x],s.h[y+1][x],s.v[y][x],s.v[y][x+1]}) do
            if not e.on then out[#out+1] = e end
        end
        return out
    end
    local function add(edge,p)
        edge.on,edge.act = true,nil
        local won = false
        for y,row in ipairs(s.boxes) do
            for x,b in ipairs(row) do
                if not b.s and #lines(y,x) == 0 then
                    b.s,won = p-1,true
                    s.scores[p] = s.scores[p]+1
                end
            end
        end
        if s.scores[1]+s.scores[2] == 25 then P.finish(s, unpack(s.scores)) end
        return won
    end
    local chosen, edges = nil, {}
    for _,way in ipairs({"h","v"}) do
        for y,row in ipairs(s[way]) do
            for x,e in ipairs(row) do
                if not e.on and not s.over then
                    e.act = way..":"..y..":"..x
                    edges[#edges+1] = e
                    if e.act == act then chosen = e end
                end
            end
        end
    end
    if chosen and not add(chosen,1) then
        repeat
            local values, best, top = {}, nil, -10
            for y=1,5 do for x=1,5 do
                local free = lines(y,x)
                for _,e in ipairs(free) do values[e] = (values[e] or 0) + (#free == 1 and 5 or #free == 2 and -1 or 0) end
            end end
            for _,e in ipairs(P.shuffle(edges)) do
                if not e.on and values[e] > top then best,top = e,values[e] end
            end
        until not best or not add(best,2) or s.over
    end
    return P.view(s,"Draw a line", "Close a box to score a point and play again. Most boxes wins.",
        { { type="dots", id="board", cols=5, rows=5, h=s.h, v=s.v, boxes=s.boxes, marks={"Y","C"}, mine=0 } })
end

function B.mahjongturns(P,s,act,pick)
    local M = require("gzreader_mahjong")
    if act == "init" then s.game = M.new("towers") end
    local g = s.game
    local function take(pair,side)
        if not M.take(g,pair[1],pair[2]) then return false end
        s.scores[side] = s.scores[side]+1
        if g.over then P.finish(s, unpack(s.scores)) elseif M.stuck(g) then M.shuffle(g) end
        return true
    end
    if act == "pair" then
        if not take(pick,1) then s.note = "Choose two matching free tiles"
        elseif not s.over then take(P.pick(M.pairsNow(g.tiles)),2) end
    end
    local tiles = {}
    local w,h = M.size(M.layout(g.layout))
    local free = {}
    for _,i in ipairs(M.freeTiles(g.tiles)) do free[i] = true end
    for i,t in ipairs(g.tiles) do
        if not t.gone then
            tiles[#tiles+1] = {id=i, x=t.x,y=t.y,z=t.z,s=t.s,n=t.n,free=free[i]}
        end
    end
    return P.view(s,"Choose a matching pair","Take a matching pair with nothing above and a free side. Most pairs wins.",
        { {type="tiles",tiles=tiles,cols=w,rows=h,act=not s.over and "pair" or nil} })
end

local names = {"Ones","Twos","Threes","Fours","Fives","Sixes","Three alike","Four alike","Full house","Small straight","Large straight","Five alike","Chance"}
local function score(dice)
    local counts, points, total = {}, {}, 0
    for i=1,6 do counts[i] = 0 end
    for _,d in ipairs(dice) do counts[d] = counts[d]+1; total = total+d end
    local run, longest, most, pair = 0,0,0,false
    for i,n in ipairs(counts) do
        points[i] = n*i
        most = math.max(most,n)
        run = n > 0 and run+1 or 0
        longest = math.max(run,longest)
        if n == 2 then pair = true end
    end
    points[7],points[8] = most >= 3 and total or 0, most >= 4 and total or 0
    points[9],points[10],points[11] = most == 3 and pair and 25 or 0, longest >= 4 and 30 or 0, longest == 5 and 40 or 0
    points[12],points[13] = most == 5 and 50 or 0,total
    return points
end

function B.fivedice(P,s,act,pick)
    local function roll() return math.random(6) end
    if act == "init" then s.cards,s.rolls,s.round = {{},{}},0,0 end
    if act == "roll" and s.rolls < 3 then
        local keep = {}
        for _,at in ipairs(pick or {}) do keep[at+1] = true end
        if s.dice and #(pick or {}) == 5 then
            s.note = "Release at least one die or choose a score"
        else
            s.dice = P.array(5,function(i) return s.dice and keep[i] and s.dice[i] or roll() end)
            s.rolls = s.rolls+1
        end
    end
    local at = act and tonumber(act:match("^score:(%d+)$"))
    if at and s.dice and not s.cards[1][names[at]] then
        s.cards[1][names[at]] = score(s.dice)[at]
        -- Each roll replaces the previous one. Keep a common face or bank a good score.
        local best, box
        local dice = P.array(5,roll)
        for turn=1,3 do
            best = -1
            for i,v in ipairs(score(dice)) do
                if v > best and not s.cards[2][names[i]] then best,box = v,i end
            end
            if best >= 24 or turn == 3 then break end
            local counts, face = {},dice[1]
            for _,d in ipairs(dice) do
                counts[d] = (counts[d] or 0)+1
                if counts[d] > counts[face] then face = d end
            end
            if counts[face] == 5 then break end
            for i,d in ipairs(dice) do if d ~= face then dice[i] = roll() end end
        end
        s.cards[2][names[box]] = best
        s.dice,s.round,s.rolls = nil,s.round+1,0
        for seat,card in ipairs(s.cards) do
            local sum, upper = 0,0
            for i,key in ipairs(names) do
                sum = sum+(card[key] or 0)
                if i <= 6 then upper = sum end
            end
            s.scores[seat] = sum+(upper >= 63 and 35 or 0)
        end
        if s.round == 13 then P.finish(s,unpack(s.scores)) end
    end
    local rows, options = {}, s.dice and score(s.dice)
    for i,key in ipairs(names) do
        local a,b = s.cards[1][key],s.cards[2][key]
        rows[i] = {t=key,cells={{t=tostring(a or options and options[i] or ""),act=not a and options and "score:"..i or nil},{t=tostring(b or "")}}}
    end
    local dice = P.array(5,function(i) return {v=s.dice and s.dice[i] or 0} end)
    return P.view(s,s.rolls == 0 and "Roll five dice" or "Keep dice or choose a score",
        "Roll up to three times, then fill one box. Score 63 in the first six boxes for 35 extra points.",
        {{type="dice",id="dice",dice=dice,pick=s.rolls>0 and s.rolls<3},
         {type="sheet",cols={{t="You",me=true},{t="Computer"}},rows=rows}},
        s.rolls<3 and {P.button("roll",s.rolls == 0 and "Roll" or "Roll again","dice")} or {})
end

return B
