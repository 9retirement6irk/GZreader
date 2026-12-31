-- The drawing palette. Keep colours as Memos' #rrggbb, including in the
-- settings. Hue runs clockwise in sixths of a turn, saturation and value 0..1.
local Ink = {}
local floor, max, min = math.floor, math.max, math.min

function Ink.valid(hex)
    if type(hex) == "string" and hex:match("^#%x%x%x%x%x%x$") then return hex:lower() end
end

function Ink.parse(text)
    local digits = text:match("^%s*#?(%x%x%x%x%x%x)%s*$")
    return digits and "#" .. digits:lower()
end

-- A fresh list, even when reading back an older or malformed setting.
function Ink.recent(saved, add)
    local list, seen = {}, {}
    local function include(value)
        local hex = Ink.valid(value)
        if hex and not seen[hex] then
            list[#list + 1] = hex
            seen[hex] = true
        end
    end
    include(add)
    if type(saved) == "table" then
        for _, value in ipairs(saved) do
            include(value)
            if #list == 5 then break end
        end
    end
    return list
end

function Ink.hsv(hex)
    local r, g, b = tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16)
    local top = max(r, g, b)
    local delta = top - min(r, g, b)
    if delta == 0 then return 0, 0, top / 255 end
    local h
    if top == r then h = ((g - b) / delta) % 6
    elseif top == g then h = (b - r) / delta + 2
    else h = (r - g) / delta + 4 end
    return h, delta / top, top / 255
end

function Ink.rgb(h, s, v)
    local high = 255 * v
    local low = high * (1 - s)
    local mid = low + (high - low) * (1 - math.abs(h % 2 - 1))
    high, low, mid = floor(high + 0.5), floor(low + 0.5), floor(mid + 0.5)
    if h < 1 then return high, mid, low
    elseif h < 2 then return mid, high, low
    elseif h < 3 then return low, high, mid
    elseif h < 4 then return low, mid, high
    elseif h < 5 then return mid, low, high
    else return high, low, mid end
end

function Ink.hex(h, s, v)
    return string.format("#%02x%02x%02x", Ink.rgb(h, s, v))
end

function Ink.polar(dx, dy, radius)
    return (math.atan2(dy, dx) * (3 / math.pi)) % 6, min(1, math.sqrt(dx * dx + dy * dy) / radius)
end

return Ink
