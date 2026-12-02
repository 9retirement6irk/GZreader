--[[
A few decoded pictures kept for a whole drawing, not for one page of it: the
pages of a notebook are mostly on the same paper, and reading that paper
again for every page (unpacked, decoded, scaled to the screen) is most of
what turning to a new page costs.

Pure: it never frees a picture itself. `put` and `clear` hand back what
fell out, for the caller to forget and free.
]]
local M = {}

--- At most this many pictures kept (a page-sized one is several MB).
M.MAX = 2

function M.new(max) return { max = max or M.MAX, list = {} } end

--- The picture kept for `source` (its data, as a string) at `size` ("WxH"), now the newest; or nil.
function M.get(c, source, size)
    for i, e in ipairs(c.list) do
        if e.source == source and e.size == size then
            table.remove(c.list, i)
            table.insert(c.list, 1, e)
            return e.bb
        end
    end
    return nil
end

--- Keeps `bb` for `source` at `size`, as the newest. Returns the pictures that fell out (oldest), a list.
function M.put(c, source, size, bb)
    local out = {}
    for i = #c.list, 1, -1 do
        local e = c.list[i]
        if e.source == source and e.size == size then
            if e.bb ~= bb then out[#out + 1] = e.bb end
            table.remove(c.list, i)
        end
    end
    table.insert(c.list, 1, { source = source, size = size, bb = bb })
    while #c.list > c.max do out[#out + 1] = table.remove(c.list).bb end
    return out
end

--- `bb` shown again (found some other way): now the newest, if it's one of the kept.
function M.touch(c, bb)
    for i, e in ipairs(c.list) do
        if e.bb == bb then
            table.remove(c.list, i)
            table.insert(c.list, 1, e)
            return true
        end
    end
    return false
end

--- True when `bb` is one of the kept.
function M.has(c, bb)
    for _i, e in ipairs(c.list) do if e.bb == bb then return true end end
    return false
end

--- Forgets everything; returns what was kept, a list.
function M.clear(c)
    local out = {}
    for _i, e in ipairs(c.list) do out[#out + 1] = e.bb end
    c.list = {}
    return out
end

return M
