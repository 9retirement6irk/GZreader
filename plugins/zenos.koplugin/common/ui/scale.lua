-- Font:getFace applies Screen:scaleBySize itself: never hand it device pixels.
--
-- GZreader: ZenOS 4.4 replaced its `Screen:scaleBySize(n)` font sizes (scaled
-- twice: once here, once by Font:getFace) with Scale.font(n), sized for the
-- 1264-pixel panels its layouts were tuned on. On a 600-pixel Kindle (the
-- Kindle 3) that would make that text about twice as big. GZreader's own sizes
-- (Home's widgets, the end of a book, the stats page…) were already given as
-- Font:getFace takes them; the rest kept ZenOS's double scaling, which GZreader's
-- screens were laid out with. So each helper here gives what the code it
-- replaced gave, and nothing on screen changes with 4.4:
--   font(n)             → Screen:scaleBySize(n), as before
--   fontFromTunedPx(px) → px, as before (a pixel size handed to getFace)
--   px(n)               → n, as before (raw pixels)
-- fontFromPx is ZenOS's (new, and correct: getFace lands on px).
local M = {}

-- (ZenOS's: the scaleBySize factor of the 1264 px panels its layouts were tuned on)
M.REFERENCE = 1264 / 600

function M.factor()
    return require("device").screen:scaleBySize(1000) / 1000
end

--- getFace size, as `Screen:scaleBySize(n)` gave it before 4.4 (GZreader).
function M.font(n)
    return math.max(1, require("device").screen:scaleBySize(n))
end

--- getFace size rendering at `px` device pixels; floored so getFace's ceil lands on px.
function M.fontFromPx(px)
    return math.floor(px / M.factor() * 100) / 100
end

--- A pixel-derived size handed to getFace, as before 4.4 (GZreader).
function M.fontFromTunedPx(px)
    return math.max(1, math.floor(px))
end

--- Pixels, as before 4.4 (GZreader: raw).
function M.px(n)
    return math.max(1, math.floor(n + 0.5))
end

return M
