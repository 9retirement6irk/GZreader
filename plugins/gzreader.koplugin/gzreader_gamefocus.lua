--[[--
Moving a mark over a game's keys and buttons with the 5-way, for games whose
things aren't in rows (a honeycomb, letters round a square, dots).

`items`: a list of { x, y, w, h }. Focus.move gives the one to go to from
`cur` towards a side ("n", "e", "s", "w"): the nearest whose middle lies that
way, one straight ahead before one off to the side. nil: nothing that way.
]]

local Focus = {}

function Focus.move(items, cur, side)
    local c = items[cur]
    if not c then return items[1] and 1 or nil end
    local cx, cy = c.x + c.w / 2, c.y + c.h / 2
    local best, best_d
    for i, t in ipairs(items) do
        if i ~= cur then
            local dx, dy = t.x + t.w / 2 - cx, t.y + t.h / 2 - cy
            local along, across
            if side == "e" then along, across = dx, dy
            elseif side == "w" then along, across = -dx, dy
            elseif side == "s" then along, across = dy, dx
            else along, across = -dy, dx end
            across = math.abs(across)
            if along > 1 and across <= along * 2.5 then
                local d = along + across * 2
                if not best_d or d < best_d then best, best_d = i, d end
            end
        end
    end
    return best
end

--- The item at a point, or nil.
function Focus.at(items, px, py)
    for i, t in ipairs(items) do
        if px >= t.x and px < t.x + t.w and py >= t.y and py < t.y + t.h then return i end
    end
end

return Focus
