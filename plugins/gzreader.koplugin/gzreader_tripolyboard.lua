-- Standard playing cards, including Tripoly's public mat and showdown.
-- Keep the SVG local. Only known suit paths, ranks and numeric counts come from the table.
local _ = require("gettext")
local black = require("ffi/blitbuffer").COLOR_BLACK
local GC = require("gzreader_gamecolour")
local RenderImage = require("ui/renderimage")
local floor, fmt = math.floor, string.format
local Board = {}

local suits = {
    H = "M0 10C-3 6-10 2-10-4C-10-10-3-12 0-6C3-12 10-10 10-4C10 2 3 6 0 10Z",
    D = "M0-11L8 0 0 11-8 0Z",
    S = "M0-11C-3-7-10-3-10 2C-10 8-3 9-1 4Q-1 8-5 10H5Q1 8 1 4C3 9 10 8 10 2C10-3 3-7 0-11Z",
    C = "M-2-1A5.5 5.5 0 1 1 2-1A5.5 5.5 0 1 1 1 5Q1 8 5 11H-5Q-1 8-1 5A5.5 5.5 0 1 1-2-1Z",
}

local function pip(code, x, y, scale, outline)
    return fmt('<path transform="translate(%s %s) scale(%s)" d="%s" stroke="%s" stroke-width="0.85"/>',
        x, y, scale, suits[code] or suits.H, outline and "#fff" or "none")
end

local function text(x, y, size, value, ink)
    local safe = tostring(value):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
    return fmt('<text x="%s" y="%s" font-size="%s" fill="%s">%s</text>', x, y, size, ink or "white", safe)
end

local function chip(value, scale)
    local count = tonumber(value) or 0
    local rim = count > 0 and "#f6c052" or "#315c49"
    return fmt([[
        <g transform="scale(%s)">
          <circle r="17" fill="%s" stroke="#fff" stroke-width="1.5"/>
          <circle r="14" fill="none" stroke="#513e22" stroke-width="2.5" stroke-dasharray="5 6"/>
          <circle r="12.5" fill="#fff9e5"/>
          %s
        </g>]], scale, rim, text(0, 6, count >= 100 and 12 or 18, count, "#111"))
end

local labels = { _("TEN"), _("JACK"), _("QUEEN"), _("KING"), _("ACE"), _("ONE SUIT"), _("KING–QUEEN"), _("KITTY") }
local function mat(a)
    local parts = { [[
        <circle r="199" fill="#144c36"/>
        <circle r="193" fill="#27653d" stroke="#fff" stroke-width="3"/>
        <circle r="81" fill="#195337" stroke="#fff" stroke-width="3"/>]] }
    local code = a.suit
    local ink = GC.on() and ((code == "H" or code == "D") and "#ff172b" or "#111") or "white"
    for i, label in ipairs(labels) do
        -- Turn the lettering towards the reader on either half. Keep the chip numbers upright.
        local angle = (i - 1) * 45 - 67.5
        local top = i > 4
        local flip = top and 180 or 0
        local value = i <= 5 and a.cards[i].chips or i == 6 and a.run or i == 7 and a.pair or a.kitty
        local mark = ""
        if i <= 5 then mark = pip(code, 0, 139, 1.48, true)
        elseif i == 6 then mark = text(0, 146, 20, "8·9·10")
        elseif i == 7 then mark = pip(code, -15, 139, 1.3, true) .. pip(code, 15, 139, 1.3, true) end
        local radius = i == 8 and 152 or 168
        local size = i == 7 and 14 or i == 6 and 16 or 20
        parts[#parts + 1] = fmt([[
            <g transform="rotate(%s)" fill="%s">
              <path d="M0 81V193" transform="rotate(-22.5)" stroke="white" stroke-width="3"/>
              <g transform="translate(0 %s) rotate(%d)">%s</g>
              <g transform="rotate(%d 0 139)">%s</g>
              <g transform="translate(0 105) rotate(%s)">%s</g>
            </g>]], angle, ink, radius, flip, text(0, size * 0.34, size, label), flip, mark, -angle, chip(value, 1))
    end
    return '<g transform="translate(200 200)">' .. table.concat(parts) .. text(0, -10, 36, _("POT"))
        .. '<g transform="translate(0 26)">' .. chip(a.pot, 1.4) .. '</g></g>'
end

-- Each side column of the number cards. The extra pips run down the center.
local columns = { [4] = { 22, 118 }, [6] = { 22, 70, 118 }, [9] = { 22, 54, 86, 118 } }
local middle = { ["2"] = { 22, 118 }, ["3"] = { 22, 70, 118 }, ["5"] = { 70 },
    ["7"] = { 46 }, ["8"] = { 46, 94 }, ["9"] = { 70 }, ["10"] = { 38, 102 } }

-- Reversible portraits with a feathered cap, tiara or crown.
local hats = {
    J = '<path fill="#ce2639" d="M33 30Q26 15 53 17L68 26 62 32Z"/><path fill="#ffcf50" d="M44 28Q30 8 25 16L32 26Z"/>',
    Q = '<path fill="#ffcf50" d="M34 24L44 27 50 14 56 27 66 24 62 33H38Z"/><circle cx="50" cy="26" r="4" fill="#ce2639"/>',
    K = '<path fill="#ffcf50" d="M33 16L42 25 50 13 58 25 67 16 63 33H37Z"/><path stroke="#ce2639" stroke-width="4" d="M38 29H62"/>',
}
local function court(rank)
    local bust = [[<g stroke="#101a30" stroke-width="1.7" stroke-linejoin="round">
        <path fill="#172c58" d="M28 70V54L40 48H60L72 54V70Z"/>
        <path fill="#e22b36" d="M29 54L50 65 71 54V64L60 70H40L29 64Z"/>
        <path fill="#ffcf50" d="M33 51L50 61 67 51 62 48H38Z"/>
        <path fill="#152242" d="M32 52Q34 23 50 23Q66 23 68 52Z"/>
        <path fill="#ffe0ae" d="M38 29H62V41Q50 64 38 41Z"/>
        <path fill="none" d="M41 36H46M54 36H59M50 36L48 42H51M46 46H54"/>
        ]] .. (rank == "K" and '<path fill="#172644" d="M38 40L50 48 62 40 59 53 50 59 41 53Z"/>' or "")
        .. hats[rank] .. '</g>'
    return '<rect x="27" y="10" width="46" height="120" fill="#fff4ce" stroke="#172644" stroke-width="2"/>'
        .. bust .. '<g transform="rotate(180 50 70)">' .. bust .. '</g>'
end

local function face(c)
    local rank = tostring(c.t or "")
    local code = c.code or tostring(c.suit or ""):sub(1, 1)
    -- Go Fish groups a rank into one target. Its suit is decorative.
    if not suits[code] then
        local i = ("A23456789TJQK"):find(rank == "10" and "T" or rank, 1, true) or 1
        code = ("SHCD"):sub((i-1)%4+1, (i-1)%4+1)
    end
    local red = code == "H" or code == "D"
    local ink = red and GC.on() and "#c81029" or "#10151e"
    local corner = text(14, 26, rank == "10" and 21 or 28, rank, ink) .. pip(code, 14, 39, 0.88)
    local parts = { '<g fill="' .. ink .. '">', corner, '<g transform="rotate(180 50 70)">', corner, '</g>' }
    if hats[rank] then
        parts[#parts + 1] = court(rank)
    elseif rank == "A" then
        parts[#parts + 1] = pip(code, 50, 70, 2.65)
    else
        local n = tonumber(rank) or 0
        local size = n >= 9 and 0.79 or 0.92
        for _i, y in ipairs(columns[n >= 9 and 9 or n >= 6 and 6 or n >= 4 and 4] or {}) do
            local scale = y > 70 and -size or size
            parts[#parts + 1] = pip(code, 36, y, scale) .. pip(code, 64, y, scale)
        end
        for _i, y in ipairs(middle[rank] or {}) do
            parts[#parts + 1] = pip(code, 50, y, y > 70 and -size or size)
        end
    end
    return table.concat(parts) .. '</g>'
end

local function paint(bb, x, y, w, h, view, body)
    local svg = '<svg xmlns="http://www.w3.org/2000/svg" width="' .. w .. '" height="' .. h .. '" viewBox="0 0 ' .. view
        .. '" text-anchor="middle" font-weight="bold"><rect width="100%" height="100%" fill="white"/>'
        .. body .. '</svg>'
    local image = RenderImage:renderSVGImageDataWithCRengine(svg, #svg, w, h)
    if image then
        bb:blitFrom(image, x, y, 0, 0, w, h)
        image:free()
        return true
    end
end

local function layout(a)
    if #a.cards == 0 then return 1, 0 end
    local rows = math.ceil(#a.cards / (a.id == "tripoly" and 9 or 7))
    return math.ceil(#a.cards / math.max(1, rows)), rows
end

function Board.want(page, a, w)
    w = math.min(w, floor(page.dimen.h * 0.75))
    if a.mat then return { want = floor(w * 0.73), min = floor(w * 0.24) } end
    local _, rows = layout(a)
    if a.id ~= "tripoly" then
        local extra = a.upcard and 1 or 0
        return { want = floor(w * (0.245 * rows + 0.27 * extra)), min = floor(w * (0.13 * rows + 0.12 * extra)) }
    end
    return { want = floor(w * 0.18 * rows), min = floor(w * 0.10 * rows) }
end

function Board.draw(page, bb, a, x, y, w, h)
    if a.mat then
        local side = math.min(w, h)
        return paint(bb, x + floor((w - side) / 2), y, side, side, "400 400", mat(a))
    end
    local cols, rows = layout(a)
    if type(a.upcard) == "table" then
        local field = floor(h / (rows + 1))
        local cw = floor(math.min(w * .19, field * .63))
        if cw > 8 then
            local cx, cy = x + floor((w - cw)/2), y + floor((field - cw*1.4)/2)
            paint(bb, cx, cy, cw, floor(cw*1.4), "100 140", face(a.upcard))
            bb:paintBorder(cx, cy, cw, floor(cw*1.4), math.max(1,floor(cw/42)), black, floor(cw/12))
        end
        y, h = y + field, h - field
    end
    if rows == 0 then return end
    local ch = floor(h / rows)
    if a.caption then
        local font = require("ui/font"):getFace("smallinfofontbold", 14)
        local caption = page:text(a.caption, font, floor(w * 0.39))
        caption:paintTo(bb, x, y + floor((ch - caption:getSize().h) / 2))
        x, w = x + floor(w * 0.40), floor(w * 0.60)
    end
    local fish = page.room and page.room.kind == "gofish"
    local badge = fish and floor(ch * .18) or 0
    local cw = math.min(floor(w / cols), floor((ch - badge) * 0.72))
    local gap = math.max(2, floor(cw * 0.05))
    local bw, bh = cw - gap * 2, floor((cw - gap * 2) * 1.4)
    if bw < 8 then return end
    for i, card in ipairs(a.cards) do
        local row = floor((i - 1) / cols)
        local count = math.min(cols, #a.cards - row * cols)
        local bx = x + floor((w - count * cw) / 2) + (i - 1) % cols * cw + gap
        local by = y + row * ch + floor((ch - badge - bh) / 2) - (card.selected and gap or 0)
        local act = type(card.act) == "string" and card.act
        local thick = math.max(2, floor(bw * 0.055))
        local inset = thick + 1
        paint(bb, bx + inset, by + inset, bw - inset * 2, bh - inset * 2, "100 140", face(card))
        local bold = card.selected or (act and not act:match("^pick:"))
        GC.border(bb, bx, by, bw, bh, bold and thick or math.max(1, floor(bw / 55)),
            bold and "#095a98", black, floor(bw * 0.09))
        if fish then
            local label = page:text(card.suit, require("ui/font"):getFace("smallinfofontbold", 15), bw)
            label:paintTo(bb, bx + floor((bw-label:getSize().w)/2), by + bh + floor((badge-label:getSize().h)/2))
        end
        if card.selected then
            GC.rounded(bb, bx + floor(bw * 0.22), by + bh - thick * 2, floor(bw * 0.56), thick * 2,
                "#095a98", black, floor(thick / 2))
        end
        if act then
            page.prefer_first = page.prefer_first or "act:" .. act
            page:target("act:" .. act, bx, by, bw, bh + badge, function() return page:act(act) end)
        end
    end
end

Board.paint = paint
return Board
