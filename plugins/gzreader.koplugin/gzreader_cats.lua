-- Meowdoku artwork shared with the Hub via make_hub_play_data.py.
local Cats = {}
Cats.palette = { "#f497b6", "#87c96f", "#e9a13d", "#8c6abd", "#55aaa1",
                 "#a77356", "#6277a6", "#efd574", "#6bc1ec", "#c96fa9" }
local head = "M12 43Q8 21 15 8Q19 4 36 23Q50 19 64 23Q81 4 85 8Q92 21 88 43C104 73 81 90 50 90C19 90-4 73 12 43Z"
local cross = '<path d="M26 26L74 74M74 26L26 74" stroke-linecap="round" fill="none" '
Cats.faces = {
    -- Tuxedo, fish, ruled-out square, pencil mark, empty slot.
    '<g stroke-linecap="round" stroke-linejoin="round"><path d="' .. head .. '" fill="#282235" stroke="#ffffff" stroke-width="5"/>'
    .. '<path d="' .. head .. '" stroke="#201c2a" stroke-width="2" fill="none"/>'
    .. '<path d="M18 34L18 16L31 28ZM82 34L82 16L69 28Z" fill="#ffa2a5"/>'
    .. '<path d="M9 65Q13 59 31 58Q45 58 50 35Q55 58 69 58Q87 59 91 65C84 96 16 96 9 65Z" fill="#fffaf1"/>'
    .. '<g fill="white"><circle cx="31" cy="49" r="12"/><circle cx="69" cy="49" r="12"/></g>'
    .. '<g fill="#251f30"><circle cx="32" cy="49" r="8"/><circle cx="68" cy="49" r="8"/></g>'
    .. '<g fill="white"><circle cx="30" cy="46" r="3"/><circle cx="66" cy="46" r="3"/></g>'
    .. '<path d="M43 59Q50 56 57 59L50 66Z" stroke="#e36b83" stroke-width="2" fill="#f58794"/>'
    .. '<path d="M50 66Q46 76 39 70M50 66Q54 76 61 70M25 68L5 64M24 73L7 77M75 68L95 64M76 73L93 77" fill="none" stroke="#302634" stroke-width="3"/></g>',
    '<path d="M72 43Q40 3 6 50Q40 96 72 57L94 73L91 50L94 27Z" fill="#ffb72c" stroke="#a45b20" stroke-width="5" stroke-linejoin="round"/>'
    .. '<circle cx="27" cy="46" r="5" fill="#432b1c"/><path d="M44 30Q60 49 44 68" fill="none" stroke="#ef871b" stroke-width="5"/>',
    cross .. 'stroke="#ffffff" stroke-width="19"/>',
    cross .. 'stroke="#363048" stroke-width="13"/>',
    '<path d="' .. head .. '" fill="currentColor"/>',
}

-- Cache only the raster sizes needed by this open board.
function Cats.paint(page, bb, n, x, y, size, mat)
    if not Cats.faces[n] or size < 1 then return false end
    local colour = require("gzreader_gamecolour").on()
    local key = size .. (colour and "c" or "g") .. n .. (mat or "")
    page.catImages = page.catImages or {}
    local img = page.catImages[key]
    if not img then
        local body = Cats.faces[n]
        if n == 5 then
            body = body:gsub("currentColor", mat or "#aaaaaa")
        elseif not colour and n == 3 then
            body = body:gsub("#ffffff", "#252525")
        end
        if not colour then
            body = body:gsub("#(%x%x)(%x%x)(%x%x)", function(r,g,b)
                local grey = math.floor(.30*tonumber(r,16) + .59*tonumber(g,16) + .11*tonumber(b,16))
                return string.format("#%02x%02x%02x",grey,grey,grey)
            end)
        end
        -- CRengine rasterizes onto white. Carry the cell tint through the illustration.
        if mat and n ~= 5 then
            body = '<rect width="100" height="100" fill="' .. mat .. '"/>' .. body
        end
        local data = string.format('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="%d" height="%d">%s</svg>',size,size,body)
        img = require("ui/renderimage"):renderSVGImageDataWithCRengine(data,#data,size,size)
        if not img then return false end
        page.catImages[key] = img
    end
    bb:blitFrom(img, x, y, 0, 0, img:getWidth(), img:getHeight())
    return true
end

function Cats.free(page)
    for _, img in pairs(page.catImages) do img:free() end
    page.catImages = nil
end

return Cats
