-- Full-screen onboarding / "what's new" slideshow widget.
-- Follows zen_toc_widget.lua conventions: InputContainer, paintTo, registerTouchZones.
--
-- Usage:
--   local QuickstartScreen = require("common/quickstart_screen")
--   UIManager:show(QuickstartScreen:new{
--       pages    = require("common/quickstart_pages").build_install_pages(ctx),
--       on_close = function() ... end,
--   })
--
-- Interactive pages support a `choices` array for user selection:
--   { title, description, choice_type = "radio"|"checkbox",
--     choices = {{ id, text, checked }...}, on_apply = function(sel_set) end }
-- or build their own widget below the description:
--   { title, description, embed = function{ show_parent, dimen, pad } -> widget with onApply() }

local InputContainer = require("ui/widget/container/inputcontainer")
local Blitbuffer     = require("ffi/blitbuffer")
local Device         = require("device")
local Font           = require("ui/font")
local Geom           = require("ui/geometry")
local Input          = require("device/input")
local TextBoxWidget  = require("ui/widget/textboxwidget")
local TextWidget     = require("ui/widget/textwidget")
local UIManager      = require("ui/uimanager")
local getFullRefreshMode = require("common/ui/refresh")
local ZenButton      = require("common/ui/zen_button")
local TitleStyle     = require("common/ui/zen_title_style")
local Screen         = Device.screen
local _              = require("gettext")

local ok_iw, ImageWidget = pcall(require, "ui/widget/imagewidget")
if not ok_iw then ImageWidget = nil end

local ok_ico, IconWidget = pcall(require, "ui/widget/iconwidget")
if not ok_ico then IconWidget = nil end

-- Grimmory build: while the guide is open, hold KOReader's "Styles have changed
-- ... reload the document?" prompt (raised when the "Reader" page applies new
-- defaults to an already-open book). The guide reloads the book itself when
-- it closes, if the styles really did go stale.
local function installReloadGuard()
    local ok, ReaderRolling = pcall(require, "apps/reader/modules/readerrolling")
    if not ok or type(ReaderRolling) ~= "table" or ReaderRolling._zen_qs_reload_guard then return end
    ReaderRolling._zen_qs_reload_guard = true
    local orig = ReaderRolling.onCheckDomStyleCoherence
    ReaderRolling.onCheckDomStyleCoherence = function(rolling, ...)
        if rawget(_G, "__ZEN_QUICKSTART_ACTIVE") then
            _G.__ZEN_QUICKSTART_PENDING_RELOAD = rolling
            return
        end
        return orig(rolling, ...)
    end
end

local function finishReloadGuard()
    _G.__ZEN_QUICKSTART_ACTIVE = nil
    local rolling = rawget(_G, "__ZEN_QUICKSTART_PENDING_RELOAD")
    _G.__ZEN_QUICKSTART_PENDING_RELOAD = nil
    if not rolling then return end
    UIManager:scheduleIn(0.6, function()
        local ui = rolling.ui
        local doc = ui and ui.document
        if doc and type(doc.isBuiltDomStale) == "function" and doc:isBuiltDomStale()
                and type(ui.reloadDocument) == "function" then
            ui:reloadDocument()
        end
    end)
end

local QuickstartScreen = InputContainer:extend{
    name     = "setup guide",
    pages    = nil,
    on_close = nil,
}

local DESC_SIZES = { 20, 18, 16 }

-- Largest face whose wrapped text fits fit_h; past the smallest, max_h truncates.
local function description_box(text, width, fit_h, max_h)
    local size, h
    for _i, candidate in ipairs(DESC_SIZES) do
        local probe = TextBoxWidget:new{
            text = text, face = Font:getFace("cfont", candidate), width = width,
            for_measurement_only = true,
        }
        size, h = candidate, probe:getSize().h
        probe:free()
        if h <= fit_h then break end
    end
    local clipped = h > max_h
    return TextBoxWidget:new{
        text      = text,
        face      = Font:getFace("cfont", size),
        width     = width,
        alignment = "center",
        height    = clipped and max_h or nil,
        height_adjust = clipped,
        height_overflow_show_ellipsis = clipped,
    }
end

function QuickstartScreen:init()
    local sw = Screen:getWidth()
    local sh = Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }

    installReloadGuard()
    _G.__ZEN_QUICKSTART_ACTIVE = true

    self.pages     = self.pages or {}
    self._page_idx = 1
    self._total    = #self.pages

    local PAD     = Screen:scaleBySize(20)
    local TITLE_H = TitleStyle.HEADER_CONTENT_HEIGHT
    local SEP_H   = TitleStyle.DIVIDER_HEIGHT
    local DOT_H   = Screen:scaleBySize(36)
    local NAV_H   = Screen:scaleBySize(64)
    -- Reserve 40% of screen height for description + dots + nav; image fills at most 60%.
    local BOTTOM_H = math.floor(sh * 0.40)
    local IMG_H    = sh - TITLE_H - SEP_H - BOTTOM_H
    local DESC_H   = BOTTOM_H - DOT_H - NAV_H

    local DOT_R   = Screen:scaleBySize(5)
    local DOT_GAP = Screen:scaleBySize(14)
    local n       = math.max(1, self._total)
    local dot_total_w = n * (DOT_R * 2) + (n - 1) * DOT_GAP

    self._L = {
        sw = sw, sh = sh, pad = PAD,
        title_h     = TITLE_H,
        sep_h       = SEP_H,
        img_y       = TITLE_H + SEP_H,
        img_h       = IMG_H,
        desc_y      = TITLE_H + SEP_H + IMG_H,
        desc_h      = DESC_H,
        dot_y       = TITLE_H + SEP_H + IMG_H + DESC_H,
        dot_h       = DOT_H,
        nav_y       = sh - NAV_H,
        nav_h       = NAV_H,
        dot_r       = DOT_R,
        dot_gap     = DOT_GAP,
        dot_start_x = math.floor((sw - dot_total_w) / 2),
    }

    -- Initialize selections from page choice defaults
    self._selections     = {}
    self._choice_area    = nil
    self._finale_btn     = nil
    self._focused_choice = nil   -- index of keyboard-focused choice row, or nil
    for i, page in ipairs(self.pages) do
        if page.choices then
            local sel = {}
            for _i, choice in ipairs(page.choices) do
                if choice.checked then
                    sel[choice.id] = true
                end
            end
            self._selections[i] = sel
        end
    end

    self:registerTouchZones({
        {
            id          = "qs_swipe",
            ges         = "swipe",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            handler     = function(ges) return self:_onSwipe(ges) end,
        },
        {
            id          = "qs_tap",
            ges         = "tap",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            handler     = function(ges) return self:_onTap(ges) end,
        },
    })

    -- Physical key bindings (only registered when device has keys)
    if Device:hasKeys() then
        self.key_events = {
            QsNextPage = {
                { Input.group.PgFwd },
                event = "QsNextPage",
            },
            QsPrevPage = {
                { Input.group.PgBack },
                event = "QsPrevPage",
            },
            QsFocusRight = {
                { "Right" },
                event = "QsFocusRight",
            },
            QsFocusLeft = {
                { "Left" },
                event = "QsFocusLeft",
            },
            QsFocusUp = {
                { "Up" },
                event = "QsFocusUp",
            },
            QsFocusDown = {
                { "Down" },
                event = "QsFocusDown",
            },
            QsConfirm = {
                { "Press" },
                event = "QsConfirm",
            },
            -- Grimmory build: Back leaves the guide (keyboard Kindles had no way out but Home)
            QsClose = {
                { Input.group.Back },
                event = "QsClose",
            },
        }
    end
end

-- Draw a radio button indicator (ring + optional filled centre).
function QuickstartScreen:_paintRadio(bb, cx, cy, r, filled)
    -- Outer filled disk in dark gray
    for dy = -r, r do
        local hw = math.floor(math.sqrt(r * r - dy * dy) + 0.5)
        if hw > 0 then
            bb:paintRect(cx - hw, cy + dy, hw * 2, 1, Blitbuffer.COLOR_DARK_GRAY)
        end
    end
    -- White interior (creates ring effect)
    local ir = math.max(0, r - 2)
    for dy = -ir, ir do
        local hw = math.floor(math.sqrt(ir * ir - dy * dy) + 0.5)
        if hw > 0 then
            bb:paintRect(cx - hw, cy + dy, hw * 2, 1, Blitbuffer.COLOR_WHITE)
        end
    end
    -- Black fill when selected
    if filled then
        local fr = math.max(1, r - 4)
        for dy = -fr, fr do
            local hw = math.floor(math.sqrt(fr * fr - dy * dy) + 0.5)
            if hw > 0 then
                bb:paintRect(cx - hw, cy + dy, hw * 2, 1, Blitbuffer.COLOR_BLACK)
            end
        end
    end
end

-- Draw a checkbox indicator (square border + optional filled centre).
function QuickstartScreen:_paintCheckbox(bb, bx, by, sz, filled)
    local col = Blitbuffer.COLOR_DARK_GRAY
    bb:paintRect(bx,          by,          sz, 2,  col)
    bb:paintRect(bx,          by + sz - 2, sz, 2,  col)
    bb:paintRect(bx,          by,          2,  sz, col)
    bb:paintRect(bx + sz - 2, by,          2,  sz, col)
    if filled then
        local p = 4
        bb:paintRect(bx + p, by + p, sz - p * 2, sz - p * 2, Blitbuffer.COLOR_BLACK)
    end
end

-- Render choices using the full image+desc band (no image on the page).
function QuickstartScreen:_paintChoicesFullBand(bb, x, y, page)
    local L   = self._L
    local sel = self._selections[self._page_idx] or {}
    local n   = #page.choices

    local band_top = y + L.img_y + L.pad
    local band_bot = y + L.dot_y - L.pad

    local choices_top
    if page.description and page.description ~= "" then
        -- Description as prompt at top of band
        local prompt_w  = L.sw - L.pad * 2
        local prompt_tb = TextBoxWidget:new{
            text      = page.description,
            face      = Font:getFace("cfont", 20),
            width     = prompt_w,
            alignment = "center",
        }
        local psz = prompt_tb:getSize()
        prompt_tb:paintTo(bb, x + math.floor((L.sw - prompt_w) / 2), band_top)
        prompt_tb:free()
        choices_top = band_top + psz.h + Screen:scaleBySize(12)
    else
        choices_top = band_top
    end

    local choices_avail = band_bot - choices_top
    local row_h = n > 0 and math.max(20, math.floor(choices_avail / n)) or 20

    self._choice_area = { y = choices_top, row_h = row_h, n = n }
    self:_paintChoiceRows(bb, x, choices_top, row_h, page, sel)
end

-- Render choices in the description band (page has an image above).
function QuickstartScreen:_paintChoicesDescBand(bb, x, y, page, desc_paint_y, dsz_h)
    local L   = self._L
    local sel = self._selections[self._page_idx] or {}
    local n   = #page.choices

    local choices_top  = desc_paint_y + dsz_h + Screen:scaleBySize(10)
    local choices_bot  = y + L.dot_y - L.pad
    local choices_avail = choices_bot - choices_top
    local row_h = n > 0 and math.max(20, math.floor(choices_avail / n)) or 20

    self._choice_area = { y = choices_top, row_h = row_h, n = n }
    self:_paintChoiceRows(bb, x, choices_top, row_h, page, sel)
end

-- Draw a thin focus ring around the focused row (keyboard navigation only).
function QuickstartScreen:_paintFocusRing(bb, x, row_y, row_w, row_h)
    local col = Blitbuffer.COLOR_BLACK
    local t   = 2  -- border thickness
    bb:paintRect(x,               row_y,               row_w, t,     col)
    bb:paintRect(x,               row_y + row_h - t,   row_w, t,     col)
    bb:paintRect(x,               row_y,               t,     row_h, col)
    bb:paintRect(x + row_w - t,   row_y,               t,     row_h, col)
end

function QuickstartScreen:_paintChoiceRows(bb, x, choices_top, row_h, page, sel)
    local L           = self._L
    local ind_sz      = Screen:scaleBySize(16)
    local ind_x       = x + L.pad * 3
    local text_x      = ind_x + ind_sz + Screen:scaleBySize(10)
    local img_avail_w = L.sw - L.pad * 4

    local focused = self._focused_choice

    for i, choice in ipairs(page.choices) do
        local row_y = choices_top + (i - 1) * row_h

        -- Focus ring for keyboard navigation
        if focused == i then
            self:_paintFocusRing(bb, x + self._L.pad, row_y + 2, self._L.sw - self._L.pad * 2, row_h - 4)
        end

        -- Reserve image space at the bottom of the row; text+indicator go above
        local img_reserve_h = 0
        if (choice.image or choice.image_bb) and ImageWidget then
            img_reserve_h = math.min(math.floor(row_h * 0.72), Screen:scaleBySize(400))
        end
        local text_h = row_h - img_reserve_h
        local mid_y  = row_y + math.floor(text_h / 2)
        local is_sel = sel[choice.id] == true

        if page.choice_type == "radio" then
            local r = math.floor(ind_sz / 2)
            self:_paintRadio(bb, ind_x + r, mid_y, r, is_sel)
        else
            local box_top = mid_y - math.floor(ind_sz / 2)
            self:_paintCheckbox(bb, ind_x, box_top, ind_sz, is_sel)
        end

        local tw = TextWidget:new{
            text    = choice.text or "",
            face    = Font:getFace("cfont", 18),
            bold    = is_sel,
            padding = 0,
        }
        local twsz = tw:getSize()
        tw:paintTo(bb, text_x, mid_y - math.floor(twsz.h / 2))
        tw:free()

        -- Image below the indicator+text
        if (choice.image or choice.image_bb) and ImageWidget then
            pcall(function()
                local iw
                if choice.image_bb then
                    iw = ImageWidget:new{
                        image                 = choice.image_bb,
                        width                 = img_avail_w,
                        height                = img_reserve_h,
                        scale_factor          = 0,
                        image_disposable      = false,
                        original_in_nightmode = false,
                    }
                else
                    iw = ImageWidget:new{
                        file         = choice.image,
                        width        = img_avail_w,
                        height       = img_reserve_h,
                        scale_factor = 0,
                        alpha        = true,
                    }
                end
                local isz = iw:getSize()
                iw:paintTo(bb, x + math.floor((L.sw - isz.w) / 2), row_y + text_h)
                iw:free()
            end)
        end
    end
end

-- GZreader: choices as tiles, each a preview (choice.image_bb or image) with
-- its label under it; the chosen one framed. Two columns (three when there's
-- room). The tiles' rectangles are kept for taps (self._tiles).
function QuickstartScreen:_paintChoiceTiles(bb, x, y, page)
    local L   = self._L
    local sel = self._selections[self._page_idx] or {}
    local n   = #page.choices
    local top = y + L.img_y + L.pad
    local bot = y + L.dot_y - Screen:scaleBySize(6)
    if page.description and page.description ~= "" then
        local prompt_w = L.sw - L.pad * 2
        local prompt = TextBoxWidget:new{
            text = page.description, face = Font:getFace("cfont", 18), width = prompt_w, alignment = "center",
        }
        prompt:paintTo(bb, x + L.pad, top)
        top = top + prompt:getSize().h + Screen:scaleBySize(12)
        prompt:free()
    end
    local cols = (n > 4 and L.sw > L.sh * 0.9) and 3 or 2
    local rows = math.ceil(n / cols)
    local gap  = Screen:scaleBySize(12)
    local tile_w = math.floor((L.sw - L.pad * 2 - gap * (cols - 1)) / cols)
    local tile_h = math.floor((bot - top - gap * (rows - 1)) / rows)
    local label_face = Font:getFace("cfont", 16)
    local label_h = TextWidget:new{ text = "Ag", face = label_face, padding = 0 }
    local lh = label_h:getSize().h
    label_h:free()
    local prev_h = tile_h - lh - Screen:scaleBySize(14)
    -- previews shaped like the screen
    local prev_w = math.min(tile_w - Screen:scaleBySize(8), math.floor(prev_h * L.sw / L.sh))
    prev_h = math.min(prev_h, math.floor(prev_w * L.sh / L.sw))
    self._tiles = {}
    self._tile_cols = cols
    for i, choice in ipairs(page.choices) do
        local c = (i - 1) % cols
        local r = math.floor((i - 1) / cols)
        -- the last row centred when it isn't full
        local in_row = (r == rows - 1) and (n - r * cols) or cols
        local row_w = in_row * tile_w + (in_row - 1) * gap
        local tx = x + math.floor((L.sw - row_w) / 2) + c * (tile_w + gap)
        local ty = top + r * (tile_h + gap)
        self._tiles[i] = { x = tx - x, y = ty - y, w = tile_w, h = tile_h }
        local is_sel = sel[choice.id] == true
        local px = tx + math.floor((tile_w - prev_w) / 2)
        local py = ty + Screen:scaleBySize(4)
        bb:paintRect(px, py, prev_w, prev_h, Blitbuffer.COLOR_LIGHT_GRAY)
        if (choice.image_bb or choice.image) and ImageWidget then
            pcall(function()
                local iw = ImageWidget:new{
                    image = choice.image_bb, file = choice.image_bb == nil and choice.image or nil,
                    width = prev_w, height = prev_h, scale_factor = 0,
                    image_disposable = false, original_in_nightmode = false, alpha = choice.image_bb == nil,
                }
                local isz = iw:getSize()
                iw:paintTo(bb, px + math.floor((prev_w - isz.w) / 2), py + math.floor((prev_h - isz.h) / 2))
                iw:free()
            end)
        end
        bb:paintBorder(px, py, prev_w, prev_h, 1, Blitbuffer.COLOR_DARK_GRAY)
        if is_sel then
            local t = Screen:scaleBySize(3)
            bb:paintBorder(px - t - 2, py - t - 2, prev_w + 2 * (t + 2), prev_h + 2 * (t + 2), t, Blitbuffer.COLOR_BLACK)
        end
        local tw = TextWidget:new{ text = choice.text or "", face = label_face, bold = is_sel, padding = 0,
            max_width = tile_w }
        local tsz = tw:getSize()
        tw:paintTo(bb, tx + math.floor((tile_w - tsz.w) / 2), py + prev_h + Screen:scaleBySize(8))
        tw:free()
        if self._focused_choice == i then
            self:_paintFocusRing(bb, tx, ty, tile_w, tile_h)
        end
    end
    self._choice_area = nil
end

-- GZreader: choices as a grid of small tiles, each an icon (choice.icon, an
-- icon name) over its label; a ticked one has a dark frame and a tick in its
-- corner. For a page with many choices to tick (the tabs). Four columns
-- (three on a narrow screen); the tiles' rectangles are kept for taps
-- (self._tiles), and the arrows move between them as on a tile page.
function QuickstartScreen.iconGrid(n, sw, sh, top, bot, pad, gap)
    local cols = sw < sh * 0.62 and 3 or 4
    local rows = math.max(1, math.ceil(n / cols))
    local tile_w = math.floor((sw - pad * 2 - gap * (cols - 1)) / cols)
    local tile_h = math.min(math.floor((bot - top - gap * (rows - 1)) / rows), math.floor(tile_w * 0.8))
    local out = { cols = cols, rows = rows, tile_w = tile_w, tile_h = tile_h }
    for i = 1, n do
        local c, r = (i - 1) % cols, math.floor((i - 1) / cols)
        -- (the last row centred when it isn't full)
        local in_row = (r == rows - 1) and (n - r * cols) or cols
        local row_w = in_row * tile_w + (in_row - 1) * gap
        out[i] = { x = math.floor((sw - row_w) / 2) + c * (tile_w + gap), y = top + r * (tile_h + gap), w = tile_w, h = tile_h }
    end
    return out
end

function QuickstartScreen:_paintChoiceIcons(bb, x, y, page)
    local L   = self._L
    local sel = self._selections[self._page_idx] or {}
    local n   = #page.choices
    local top = L.img_y + L.pad
    local bot = L.dot_y - Screen:scaleBySize(6)
    if page.description and page.description ~= "" then
        local prompt = TextBoxWidget:new{
            text = page.description, face = Font:getFace("cfont", 18), width = L.sw - L.pad * 2, alignment = "center",
        }
        prompt:paintTo(bb, x + L.pad, y + top)
        top = top + prompt:getSize().h + Screen:scaleBySize(8)
        prompt:free()
    end
    -- how many are ticked, of how many the page allows
    local count = 0
    for _k, v in pairs(sel) do if v == true then count = count + 1 end end
    if page.max_selections then
        local T = require("ffi/util").template
        local cw = TextWidget:new{ text = T(_("%1 of %2 chosen"), count, page.max_selections), face = Font:getFace("cfont", 15),
            bold = count >= page.max_selections, padding = 0 }
        local csz = cw:getSize()
        cw:paintTo(bb, x + math.floor((L.sw - csz.w) / 2), y + top)
        top = top + csz.h + Screen:scaleBySize(10)
        cw:free()
    end
    local gap  = Screen:scaleBySize(8)
    local grid = QuickstartScreen.iconGrid(n, L.sw, L.sh, top, bot, L.pad, gap)
    local label_face = Font:getFace("cfont", 14)
    local probe = TextWidget:new{ text = "Ag", face = label_face, padding = 0 }
    local lh = probe:getSize().h
    probe:free()
    local border = Screen:scaleBySize(1)
    local thick  = Screen:scaleBySize(3)
    local icon_sz = math.max(Screen:scaleBySize(16), math.min(grid.tile_h - lh - Screen:scaleBySize(14), math.floor(grid.tile_w * 0.45)))
    self._tiles = {}
    self._tile_cols = grid.cols
    for i, choice in ipairs(page.choices) do
        local t = grid[i]
        self._tiles[i] = t
        local tx, ty = x + t.x, y + t.y
        local is_sel = sel[choice.id] == true
        bb:paintBorder(tx, ty, t.w, t.h, is_sel and thick or border, is_sel and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY, Screen:scaleBySize(6))
        local used_h = icon_sz + Screen:scaleBySize(4) + lh
        local iy = ty + math.floor((t.h - used_h) / 2)
        if choice.icon and IconWidget then
            pcall(function()
                -- (as the tab bar finds a tab's icon: the file in ZenOS's icons, an icon pack's
                -- first; else a name KOReader knows)
                local file
                local ok_root, root = pcall(require, "common/plugin_root")
                local ok_utils, utils = pcall(require, "common/utils")
                if ok_root and root and ok_utils and utils and utils.resolveIcon then
                    file = utils.resolveIcon(root .. "/icons/", choice.icon)
                end
                local ico = IconWidget:new{ icon = (not file) and choice.icon or nil, file = file, width = icon_sz, height = icon_sz }
                ico:paintTo(bb, tx + math.floor((t.w - icon_sz) / 2), iy)
                ico:free()
            end)
        end
        local tw = TextWidget:new{ text = choice.text or "", face = label_face, bold = is_sel, padding = 0,
            max_width = t.w - Screen:scaleBySize(8) }
        local tsz = tw:getSize()
        tw:paintTo(bb, tx + math.floor((t.w - tsz.w) / 2), iy + icon_sz + Screen:scaleBySize(4))
        tw:free()
        if is_sel then
            -- a tick in the corner: a dark square with a white tick drawn in it
            local q = Screen:scaleBySize(18)
            local qx, qy = tx + t.w - q - thick, ty + thick
            bb:paintRect(qx, qy, q, q, Blitbuffer.COLOR_BLACK)
            local u = q / 6
            for k = 0, math.floor(u * 1.5) do
                bb:paintRect(math.floor(qx + u * 1.2 + k), math.floor(qy + u * 3 + k), 2, 2, Blitbuffer.COLOR_WHITE)
            end
            for k = 0, math.floor(u * 2.6) do
                bb:paintRect(math.floor(qx + u * 2.7 + k), math.floor(qy + u * 4.5 - k), 2, 2, Blitbuffer.COLOR_WHITE)
            end
        end
        if self._focused_choice == i then
            self:_paintFocusRing(bb, tx - 2, ty - 2, t.w + 4, t.h + 4)
        end
    end
    self._choice_area = nil
end

-- GZreader: a tap or a press on tile `i` of an icon page: ticked or unticked
-- (not past the page's max_selections; a page's on_toggle may answer it).
function QuickstartScreen:_toggleChoice(page, i)
    local choice = page.choices[i]
    if not choice then return false end
    local sel = self._selections[self._page_idx] or {}
    if sel[choice.id] ~= true and page.max_selections then
        local count = 0
        for _k, v in pairs(sel) do if v == true then count = count + 1 end end
        if count >= page.max_selections then return true end
    end
    sel[choice.id] = sel[choice.id] ~= true
    if type(page.on_toggle) == "function" then sel = page.on_toggle(sel, choice.id) or sel end
    self._selections[self._page_idx] = sel
    UIManager:setDirty(self, function() return "ui", self.dimen end)
    return true
end

function QuickstartScreen:paintTo(bb, x, y)
    local L = self._L

    bb:paintRect(x, y, L.sw, L.sh, Blitbuffer.COLOR_WHITE)

    local page = self.pages[self._page_idx] or {}
    local has_icon  = (page.icon or page.icon_file) and IconWidget ~= nil
    local has_image = (page.image or page.image_bb) and ImageWidget ~= nil
    local has_visual = has_icon or has_image

    -- -------------------------------------------------------------------------
    -- Title bar
    -- -------------------------------------------------------------------------
    local title_tw = TextWidget:new{
        text    = page.title or "",
        face    = TitleStyle.getTitleFace(),
        bold    = true,
        padding = 0,
        max_width = L.sw - L.pad * 2,
    }
    local tsz = title_tw:getSize()
    title_tw:paintTo(bb,
        x + math.floor((L.sw - tsz.w) / 2),
        y + TitleStyle.VERTICAL_PADDING + math.floor((TitleStyle.ROW_HEIGHT - tsz.h) / 2))
    title_tw:free()

    bb:paintRect(x, y + L.title_h, L.sw, L.sep_h, TitleStyle.DIVIDER_COLOR)

    -- -------------------------------------------------------------------------
    -- Interactive page without image: use full image+desc band for content
    -- -------------------------------------------------------------------------
    if page.color_picker or page.embed then
        local prompt = TextBoxWidget:new{
            text = page.description,
            face = Font:getFace("cfont", 20),
            width = L.sw - L.pad * 2,
            alignment = "center",
        }
        local prompt_y = L.img_y + L.pad
        prompt:paintTo(bb, x + L.pad, y + prompt_y)
        local picker_y = prompt_y + prompt:getSize().h + L.pad
        prompt:free()
        if not self[1] then
            local dimen = Geom:new{ w = L.sw, h = L.dot_y - picker_y - L.pad }
            self[1] = page.embed and page.embed{ show_parent = self, dimen = dimen, pad = L.pad }
                or require("common/ui/color_wheel_widget"):new{
                    embedded = true,
                    show_parent = self,
                    title_text = page.title,
                    hex = page.color_picker.hex,
                    opacity = page.color_picker.opacity,
                    callback = page.color_picker.callback,
                    width = math.min(L.sw - L.pad * 4, Screen:scaleBySize(360)),
                    dimen = dimen,
                }
        end
        self[1]:paintTo(bb, x, y + picker_y)
        self._choice_area = nil
    elseif page.choices and page.choice_layout == "tiles" then
        self:_paintChoiceTiles(bb, x, y, page)
    elseif page.choices and page.choice_layout == "icons" then
        self:_paintChoiceIcons(bb, x, y, page)
    elseif page.choices and not has_visual then
        self:_paintChoicesFullBand(bb, x, y, page)
    else
        -- Static page or choice page with an illustrative image

        -- Text that outgrows its band takes room from the visual.
        local desc_w  = L.sw - L.pad * 2
        local stacked = page.choices or page.finale -- more content follows the text
        local fit_h   = stacked and math.floor(L.desc_h / 2) or L.desc_h
        local max_grow = math.floor(L.img_h * 0.4)
        local desc_tb = description_box(page.description or "", desc_w, fit_h, fit_h + max_grow)
        local dsz     = desc_tb:getSize()
        local grow    = math.min(math.max(0, dsz.h - fit_h), max_grow)
        local img_h   = L.img_h - grow

        -- Image area
        if has_icon then
            pcall(function()
                local max_h  = img_h - Screen:scaleBySize(8)
                local requested_sz = page.icon_size and Screen:scaleBySize(page.icon_size)
                local icon_sz = requested_sz and math.min(requested_sz, max_h)
                    or math.min(L.sw - L.pad * 2, max_h)
                local ico = IconWidget:new{
                    icon   = page.icon_file == nil and page.icon or nil,
                    file   = page.icon_file,
                    width  = icon_sz,
                    height = icon_sz,
                }
                local isz = ico:getSize()
                ico:paintTo(bb,
                    x + math.floor((L.sw - isz.w) / 2),
                    y + L.img_y + math.floor((img_h - isz.h) / 2))
                ico:free()
            end)
        elseif has_image then
            pcall(function()
                local max_w = L.sw - L.pad * 2
                local max_h = img_h - Screen:scaleBySize(8)
                local iw
                if page.image_bb then
                    iw = ImageWidget:new{
                        image                 = page.image_bb,
                        width                 = max_w,
                        height                = max_h,
                        scale_factor          = 0,
                        image_disposable      = false,
                        original_in_nightmode = false,
                    }
                else
                    iw = ImageWidget:new{
                        file         = page.image,
                        width        = max_w,
                        height       = max_h,
                        scale_factor = 0,
                        alpha        = true,
                    }
                end
                local isz = iw:getSize()
                iw:paintTo(bb,
                    x + math.floor((L.sw - isz.w) / 2),
                    y + L.img_y + math.floor((img_h - isz.h) / 2))
                iw:free()
            end)
        end

        -- Description text
        local desc_paint_y = y + L.desc_y - grow
            + (stacked and L.pad or math.floor((L.desc_h + grow - dsz.h) / 2))
        desc_tb:paintTo(bb, x + math.floor((L.sw - desc_w) / 2), desc_paint_y)
        desc_tb:free()

        if page.choices then
            self:_paintChoicesDescBand(bb, x, y, page, desc_paint_y, dsz.h)
        elseif page.finale then
            self:_paintFinaleButton(bb, x, y, desc_paint_y, dsz.h)
            self._choice_area = nil
        else
            self._choice_area = nil
        end
    end

    -- -------------------------------------------------------------------------
    -- Dot indicators
    -- -------------------------------------------------------------------------
    local dot_cy = y + L.dot_y + math.floor(L.dot_h / 2)
    for i = 1, self._total do
        local dcx = x + L.dot_start_x + (i - 1) * (L.dot_r * 2 + L.dot_gap) + L.dot_r
        local color = (i == self._page_idx)
            and Blitbuffer.COLOR_BLACK
            or  Blitbuffer.COLOR_LIGHT_GRAY
        for row = -L.dot_r, L.dot_r do
            local half = math.floor(math.sqrt(L.dot_r * L.dot_r - row * row) + 0.5)
            if half > 0 then
                bb:paintRect(dcx - half, dot_cy + row, half * 2, 1, color)
            end
        end
    end

    -- -------------------------------------------------------------------------
    -- Navigation row
    -- -------------------------------------------------------------------------
    local nav_top = y + L.nav_y
    bb:paintRect(x, nav_top, L.sw, 1, Blitbuffer.COLOR_LIGHT_GRAY)

    local nav_cy   = nav_top + math.floor(L.nav_h / 2)
    local icon_sz  = Screen:scaleBySize(24)
    local icon_gap = Screen:scaleBySize(6)

    if self._page_idx > 1 then
        local prev_tw = TextWidget:new{
            text    = _("Prev"),
            face    = Font:getFace("cfont", 20),
            fgcolor = Blitbuffer.COLOR_BLACK,
            padding = 0,
        }
        local psz = prev_tw:getSize()
        if IconWidget then
            pcall(function()
                local ico = IconWidget:new{
                    icon   = "chevron.left",
                    width  = icon_sz,
                    height = icon_sz,
                }
                ico:paintTo(bb, x + L.pad, nav_cy - math.floor(icon_sz / 2))
                ico:free()
            end)
        end
        prev_tw:paintTo(bb,
            x + L.pad + icon_sz + icon_gap,
            nav_cy - math.floor(psz.h / 2))
        prev_tw:free()
    end

    local is_last = (self._page_idx == self._total)
    if not (is_last and page.finale) then
        local next_lbl     = is_last and _("Get Started") or _("Next")
        local show_chevron = not is_last and IconWidget ~= nil
        local next_tw      = TextWidget:new{
            text    = next_lbl,
            face    = Font:getFace("cfont", 20),
            bold    = is_last,
            fgcolor = Blitbuffer.COLOR_BLACK,
            padding = 0,
        }
        local nsz     = next_tw:getSize()
        local total_w = nsz.w + (show_chevron and (icon_gap + icon_sz) or 0)
        next_tw:paintTo(bb,
            x + L.sw - L.pad - total_w,
            nav_cy - math.floor(nsz.h / 2))
        next_tw:free()
        if show_chevron then
            pcall(function()
                local ico = IconWidget:new{
                    icon   = "chevron.right",
                    width  = icon_sz,
                    height = icon_sz,
                }
                ico:paintTo(bb,
                    x + L.sw - L.pad - icon_sz,
                    nav_cy - math.floor(icon_sz / 2))
                ico:free()
            end)
        end
    end
end

function QuickstartScreen:_paintFinaleButton(bb, x, y, desc_paint_y, desc_h)
    local L     = self._L
    local btn_w = Screen:scaleBySize(240)
    local btn_h = Screen:scaleBySize(54)
    local PAD   = Screen:scaleBySize(12)

    local avail_top = desc_paint_y + desc_h + PAD
    local avail_bot = y + L.dot_y - PAD
    local btn_x     = x + math.floor((L.sw - btn_w) / 2)
    local btn_y     = avail_top + math.floor((avail_bot - avail_top - btn_h) / 2)

    self._finale_btn = ZenButton.paintFilled(
        bb, btn_x, btn_y, btn_w, btn_h, _("Get Started"), 22)
end

function QuickstartScreen:setPage(n)
    if n < 1 or n > self._total then return end
    if self[1] then
        self[1]:onApply()
        self[1]:free()
        self[1] = nil
    end
    self._page_idx       = n
    self._choice_area    = nil
    self._tiles          = nil
    self._finale_btn     = nil
    self._focused_choice = nil  -- reset focus when page changes
    UIManager:setDirty(self, function()
        return "ui", self.dimen
    end)
end

-- ---------------------------------------------------------------------------
-- Physical key handlers
-- ---------------------------------------------------------------------------

function QuickstartScreen:onQsNextPage()
    self:_nextPage()
    return true
end

function QuickstartScreen:onQsPrevPage()
    self:_prevPage()
    return true
end

-- GZreader: the arrows move between tiles (a tile page), by `step`
function QuickstartScreen:_moveTile(step)
    local page = self.pages[self._page_idx] or {}
    local n = #page.choices
    local cur = self._focused_choice
    if not cur then
        -- start on the chosen tile
        local sel = self._selections[self._page_idx] or {}
        for i, c in ipairs(page.choices) do if sel[c.id] then cur = i end end
        -- (an icon page has several ticked: from its first tile)
        if page.choice_layout == "icons" then cur = 1 end
        cur = cur or 1
    else
        cur = cur + step
    end
    self._focused_choice = math.max(1, math.min(n, cur))
    UIManager:setDirty(self, function() return "ui", self.dimen end)
    return true
end

-- Right arrow: step an embedded slider, else advance page (same as PgFwd for non-choice pages)
function QuickstartScreen:onQsFocusRight()
    local page = self.pages[self._page_idx] or {}
    if page.choice_layout == "tiles" or page.choice_layout == "icons" then return self:_moveTile(1) end
    if self[1] and self[1].step then
        self[1]:step(1)
    elseif not page.choices then
        self:_nextPage()
    end
    return true
end

-- Left arrow: step an embedded slider, else go back a page (same as PgBack for non-choice pages)
function QuickstartScreen:onQsFocusLeft()
    local page = self.pages[self._page_idx] or {}
    if page.choice_layout == "tiles" or page.choice_layout == "icons" then return self:_moveTile(-1) end
    if self[1] and self[1].step then
        self[1]:step(-1)
    elseif not page.choices then
        self:_prevPage()
    end
    return true
end

-- Up arrow: move keyboard focus up in choice list
function QuickstartScreen:onQsFocusUp()
    local page = self.pages[self._page_idx] or {}
    if page.choice_layout == "tiles" or page.choice_layout == "icons" then return self:_moveTile(-(self._tile_cols or 2)) end
    if page.choices and #page.choices > 0 then
        local cur = self._focused_choice or 1
        self._focused_choice = math.max(1, cur - 1)
        UIManager:setDirty(self, function() return "ui", self.dimen end)
    end
    return true
end

-- Down arrow: move keyboard focus down in choice list
function QuickstartScreen:onQsFocusDown()
    local page = self.pages[self._page_idx] or {}
    if page.choice_layout == "tiles" or page.choice_layout == "icons" then return self:_moveTile(self._tile_cols or 2) end
    if page.choices and #page.choices > 0 then
        local cur = self._focused_choice or 0
        self._focused_choice = math.min(#page.choices, cur + 1)
        UIManager:setDirty(self, function() return "ui", self.dimen end)
    end
    return true
end

-- Enter/Press: open an embedded font family menu, confirm focused choice, or advance page / activate finale button
function QuickstartScreen:onQsConfirm()
    local page = self.pages[self._page_idx] or {}
    local fc   = self._focused_choice
    local family_button = self[1] and self[1].family_button
    if family_button then
        family_button.callback()
    elseif page.choices and #page.choices > 0 and fc then
        local choice = page.choices[fc]
        if choice then
            local sel = self._selections[self._page_idx] or {}
            if page.choice_type == "radio" then
                sel = { [choice.id] = true }
            else
                if sel[choice.id] ~= true and page.max_selections then
                    local count = 0
                    for _k, v in pairs(sel) do if v == true then count = count + 1 end end
                    if count >= page.max_selections then return true end
                end
                sel[choice.id] = sel[choice.id] ~= true
                -- GZreader: a page can answer a tick (one of two boxes at most: on_toggle)
                if type(page.on_toggle) == "function" then sel = page.on_toggle(sel, choice.id) or sel end
            end
            self._selections[self._page_idx] = sel
            UIManager:setDirty(self, function() return "ui", self.dimen end)
        end
    else
        -- No focused choice: advance to next page (or close on finale)
        self:_nextPage()
    end
    return true
end

-- Call on_apply for the current page if it has choices (forward navigation only).
function QuickstartScreen:_applyCurrentPage()
    local page = self.pages[self._page_idx] or {}
    -- (GZreader: a page without choices may have one too: the last page's)
    if type(page.on_apply) == "function" then
        local sel = self._selections[self._page_idx] or {}
        pcall(page.on_apply, sel)
    end
end

function QuickstartScreen:_nextPage()
    self:_applyCurrentPage()
    -- (GZreader: a page's answer can change the next page's choices: its defaults again)
    local nxt = self.pages[self._page_idx + 1]
    if type(nxt) == "table" and nxt.reset_selection and nxt.choices then
        local sel = {}
        for _i, choice in ipairs(nxt.choices) do
            if choice.checked then sel[choice.id] = true end
        end
        self._selections[self._page_idx + 1] = sel
        nxt.reset_selection = nil
    end
    if self._page_idx >= self._total then
        self:onClose()
    else
        self:setPage(self._page_idx + 1)
    end
end

function QuickstartScreen:_prevPage()
    if self._page_idx > 1 then
        self:setPage(self._page_idx - 1)
    end
end

function QuickstartScreen:_onSwipe(ges)
    if ges.direction == "west" then
        self:_nextPage()
    elseif ges.direction == "east" then
        self:_prevPage()
    end
    return true
end

function QuickstartScreen:_onTap(ges)
    local p = ges.pos
    local L = self._L

    -- Navigation row
    if p.y >= L.nav_y then
        local page = self.pages[self._page_idx] or {}
        if p.x < math.floor(L.sw / 2) then
            self:_prevPage()
        elseif not page.finale then
            -- On finale pages the nav-row right side is blank; only the
            -- rendered Get Started button should fire the close callback.
            self:_nextPage()
        end
        return true
    end

    -- Finale button
    local fb = self._finale_btn
    if fb and p.x >= fb.x and p.x < fb.x + fb.w and p.y >= fb.y and p.y < fb.y + fb.h then
        self:_nextPage()
        return true
    end

    -- Dot row — jump to page
    if p.y >= L.dot_y and p.y < L.dot_y + L.dot_h then
        for i = 1, self._total do
            local dx = L.dot_start_x + (i - 1) * (L.dot_r * 2 + L.dot_gap)
            if p.x >= dx and p.x < dx + L.dot_r * 2 then
                if i > self._page_idx then self:_applyCurrentPage() end
                self:setPage(i)
                return true
            end
        end
    end

    -- GZreader: tiles
    local page_t = self.pages[self._page_idx] or {}
    if page_t.choice_layout == "tiles" and self._tiles then
        for i, t in ipairs(self._tiles) do
            if p.x >= t.x and p.x < t.x + t.w and p.y >= t.y and p.y < t.y + t.h and page_t.choices[i] then
                self._selections[self._page_idx] = { [page_t.choices[i].id] = true }
                UIManager:setDirty(self, function() return "ui", self.dimen end)
                return true
            end
        end
    end

    -- GZreader: an icon page's tiles (tick boxes)
    if page_t.choice_layout == "icons" and self._tiles then
        for i, t in ipairs(self._tiles) do
            if p.x >= t.x and p.x < t.x + t.w and p.y >= t.y and p.y < t.y + t.h then
                return self:_toggleChoice(page_t, i)
            end
        end
    end

    -- Choice rows
    local ca = self._choice_area
    if ca and p.y >= ca.y and p.y < ca.y + ca.n * ca.row_h then
        local idx = math.floor((p.y - ca.y) / ca.row_h) + 1
        if idx >= 1 and idx <= ca.n then
            local page = self.pages[self._page_idx] or {}
            if page.choices and page.choices[idx] then
                local choice = page.choices[idx]
                local sel    = self._selections[self._page_idx] or {}
                if page.choice_type == "radio" then
                    sel = { [choice.id] = true }
                else
                    if sel[choice.id] ~= true and page.max_selections then
                        local count = 0
                        for _k, v in pairs(sel) do if v == true then count = count + 1 end end
                        if count >= page.max_selections then return true end
                    end
                    sel[choice.id] = sel[choice.id] ~= true
                    -- GZreader: a page can answer a tick (one of two boxes at most: on_toggle)
                    if type(page.on_toggle) == "function" then sel = page.on_toggle(sel, choice.id) or sel end
                end
                self._selections[self._page_idx] = sel
                UIManager:setDirty(self, function() return "ui", self.dimen end)
                return true
            end
        end
    end

    return true
end

function QuickstartScreen:onCloseWidget()
    finishReloadGuard() -- however the guide was closed
    -- Free any dynamically composed cover blitbuffers.
    for _i, page in ipairs(self.pages or {}) do
        if page.image_bb then
            page.image_bb:free()
            page.image_bb = nil
        end
        for _j, choice in ipairs(page.choices or {}) do
            if choice.image_bb then
                choice.image_bb:free()
                choice.image_bb = nil
            end
        end
    end
end

function QuickstartScreen:onShow()
    UIManager:setDirty(self, function()
        return "partial", self.dimen
    end)
end

function QuickstartScreen:onQsClose()
    self:onClose()
    return true
end

function QuickstartScreen:onClose()
    if self._closed then return end
    self._closed = true
    finishReloadGuard()
    if self[1] then self[1]:onApply() end
    UIManager:setDirty(nil, getFullRefreshMode())
    UIManager:close(self)
    -- Block filebrowser taps for 1.5s so the close-gesture doesn't open a file.
    _G.__ZEN_QUICKSTART_JUST_CLOSED = true
    UIManager:scheduleIn(1.5, function() _G.__ZEN_QUICKSTART_JUST_CLOSED = nil end)
    -- Evict quickstart modules so Lua GC can free all closures and page data.
    package.loaded["common/quickstart_screen"] = nil
    package.loaded["common/quickstart_pages"]  = nil
    if self.on_close then
        self.on_close()
    end
end

return QuickstartScreen
