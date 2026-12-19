-- Trim only the outer paper of a single full-page picture. Work on the
-- freshly rendered page, before CreDocument caches it, never on the EPUB.
local Crop = {}

-- A single dark pixel stops a cut, even a page number or a thin rule.
-- If an edge has no clear boundary in the outer tenth, leave it alone.
function Crop.bounds(w, h, ink)
    local pad = math.max(2, math.ceil(math.min(w, h) / 100))
    local function edge(vertical, reverse)
        local size, span = w, h
        if vertical then size, span = h, w end
        for d = 0, math.floor(size / 10) do
            local a = reverse and size - 1 - d or d
            for b = 0, span - 1 do
                local x, y = a, b
                if vertical then x, y = b, a end
                if ink(x, y) then return math.max(0, d - pad) end
            end
        end
        return 0
    end
    local l, r = edge(false, false), edge(false, true)
    local t, b = edge(true, false), edge(true, true)
    if l + r + t + b == 0 then return end
    return l, t, w - l - r, h - t - b
end

function Crop.draw(doc, inverted)
    if doc._view_mode ~= doc.PAGE_VIEW_MODE or doc:getVisiblePageCount() ~= 1
        or doc._drawn_images_count ~= 1 then return end
    local bb, m = doc.buffer, doc:getPageMargins()
    local w, h = bb.w - m.left - m.right, bb.h - m.top - m.bottom
    -- Ignore letterboxed spreads, inline pictures, and non-page views.
    if w < 64 or h < 64 or doc:getHeaderHeight() > 0
        or doc._drawn_images_surface_ratio * bb.w * bb.h < w * h * 0.995 then return end
    local x, y, cw, ch = Crop.bounds(w, h, function(px, py)
        local gray = bb:getPixel(m.left + px, m.top + py):getColor8().a
        if inverted then gray = 255 - gray end
        return gray < 190
    end)
    if not x then return end
    local region = bb:viewport(m.left + x, m.top + y, cw, ch)
    local scaled = require("ffi/mupdf").scaleBlitBuffer(region, w, h)
    bb:blitFrom(scaled, m.left, m.top, 0, 0, w, h)
    scaled:free()
end

return Crop
