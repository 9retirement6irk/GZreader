-- Quickstart slideshow page definitions.
-- build_install_pages(ctx): called on first install with { plugin, config }.
-- build_update_pages(version): returns release pages for an update.
-- UPDATE_PAGES: static pages keyed by version string.
-- Each page: { title = string, image = string|nil, description = string }
-- Interactive pages also have: choice_type, choices, on_apply.

local M = {}

local _ = require("gettext")
local T = require("ffi/util").template
local icons = require("common/inline_icon_map")
local ConfigManager = require("config/manager")
local CoverUtils = require("common/cover_utils")
local LibraryFontPath = require("common/library_font_path")
local paths = require("common/paths")
local PresetStore = require("config/preset_store")
local ReaderDefaults = require("common/reader_defaults")
local Accent = require("common/ui/accent")
local Scale = require("common/ui/scale")

local _plugin_root = require("common/plugin_root") or ""


-- Load up to `n` book covers. ReadHistory first, then home-dir scan to fill.
-- Returns array of { bb, w, h, progress, status } -- caller owns the blitbuffer copies.
-- books (optional) collects { title, authors } of up to `n` indexed books, cover or not.
local function loadQuickstartCovers(n, books)
    local ok, BIM = pcall(require, "bookinfomanager")
    if not ok or type(BIM) ~= "table" or type(BIM.getBookInfo) ~= "function" then
        return {}
    end
    local lfs    = require("libs/libkoreader-lfs")
    local ok_ds, DocSettings = pcall(require, "docsettings")
    local covers = {}
    local seen   = {}

    local function try_add(path)
        if #covers >= n or not path or seen[path] then return end
        seen[path] = true
        if lfs.attributes(path, "mode") ~= "file" then return end
        local info = BIM:getBookInfo(path, true)
        if books and #books < n and info and info.title then
            books[#books + 1] = { title = info.title, authors = (info.authors or ""):gsub("\n", ", ") }
        end
        if info and info.has_cover and info.cover_bb
                and info.cover_fetched and not info.ignore_cover then
            local progress, status = nil, nil
            if ok_ds then
                pcall(function()
                    local ds = DocSettings:open(path)
                    progress = ds:readSetting("percent_finished")
                    local summary = ds:readSetting("summary")
                    status = summary and summary.status
                end)
            end
            table.insert(covers, { bb = info.cover_bb:copy(), w = info.cover_w, h = info.cover_h, progress = progress, status = status, title = info.title, authors = info.authors, pages = info.pages })
        end
    end

    local rh_ok, ReadHistory = pcall(require, "readhistory")
    if rh_ok and ReadHistory and ReadHistory.hist then
        for _i, entry in ipairs(ReadHistory.hist) do
            if #covers >= n then break end
            try_add(entry.file)
        end
    end

    if #covers < n then
        local home = paths.getHomeDir()
        if home and lfs.attributes(home, "mode") == "directory" then
            local file_list = {}
            for fname in lfs.dir(home) do
                if fname ~= "." and fname ~= ".." then
                    local fpath = home .. "/" .. fname
                    if lfs.attributes(fpath, "mode") == "file" then
                        table.insert(file_list, fpath)
                    end
                end
            end
            table.sort(file_list)
            for _i, path in ipairs(file_list) do
                if #covers >= n then break end
                try_add(path)
            end
        end
    end

    return covers
end

-- Downward-pointing pentagon badge shape (matches browser_cover_badges).
local function paintPentagon(bb, bx, by, bw, bh, color)
    local rect_h = math.floor(bh * 30 / 42)
    local tip_h  = bh - rect_h
    bb:paintRect(bx, by, bw, rect_h, color)
    for row = 0, tip_h - 1 do
        local frac = (row + 1) / tip_h
        local rw   = math.max(2, math.floor(bw * (1 - frac)))
        local rx   = bx + math.floor((bw - rw) / 2)
        bb:paintRect(rx, by + rect_h + row, rw, 1, color)
    end
end

-- Checkmark drawn as two diagonal line segments.
local function paintCheck(bb, bx, by, bw, bh, color)
    local tk = math.max(2, math.floor(math.min(bw, bh) / 8))
    local function drawLine(x0, y0, x1, y1)
        local steps = math.max(math.abs(x1 - x0), math.abs(y1 - y0))
        if steps == 0 then steps = 1 end
        for i = 0, steps do
            local t = i / steps
            bb:paintRect(math.floor(x0 + t*(x1-x0)), math.floor(y0 + t*(y1-y0)), tk, tk, color)
        end
    end
    drawLine(bx+math.floor(bw*0.08), by+math.floor(bh*0.62), bx+math.floor(bw*0.30), by+math.floor(bh*0.82))
    drawLine(bx+math.floor(bw*0.30), by+math.floor(bh*0.82), bx+math.floor(bw*0.82), by+math.floor(bh*0.18))
end

-- Paint a progress/status badge (pentagon, matches browser_cover_badges) at the top-right
-- of a cover cell in a canvas. NOT pre-inverted -- night mode inverts it once naturally.
local function paintCoverBadge(canvas, Blitbuffer, Font, TextWidget, Screen,
                               cell_x, cell_y, cell_w, progress, status)
    local do_check = (status == "complete") or (progress and progress >= 1.0)
    local do_tbr = not do_check and (status == "tbr")
    local do_pause = not do_check and (status == "abandoned")
    local do_pct   = not do_check and not do_tbr and not do_pause and (progress and progress > 0)
    if not (do_check or do_tbr or do_pause or do_pct) then return end
    local badge_size = math.max(Screen:scaleBySize(16), math.floor(cell_w * 0.14))
    local bw = math.floor(badge_size * 1.2)
    local bh = math.floor(badge_size * 1.1)
    local bdg_x = cell_x + cell_w - bw - math.floor(bw * 0.25)
    local bdg_y = cell_y + 2
    paintPentagon(canvas, bdg_x - 2, bdg_y - 2, bw + 4, bh + 4, Blitbuffer.COLOR_BLACK)
    paintPentagon(canvas, bdg_x, bdg_y, bw, bh, Blitbuffer.COLOR_LIGHT_GRAY)
    local rect_h = math.floor(bh * 30 / 42)
    local pad_x  = math.floor(bw * 0.12)
    local pad_y  = math.floor(rect_h * 0.15)
    local icon_w = bw - 2 * pad_x
    local icon_h = rect_h - 2 * pad_y
    if do_check then
        local sq   = math.min(icon_w, icon_h)
        paintCheck(canvas,
            bdg_x + pad_x + math.floor((icon_w - sq) / 2),
            bdg_y + pad_y + math.floor((icon_h - sq) / 2),
            sq, sq, Blitbuffer.COLOR_BLACK)
    elseif Font and TextWidget then
        local font_sz = math.max(7, Scale.fontFromTunedPx(
            badge_size * ((do_tbr or do_pause) and 0.40 or 0.24)))
        local tw = TextWidget:new{
            text    = do_tbr and icons.tbr
                or (do_pause and icons.on_hold or (math.floor(100 * progress) .. "%")),
            face    = Font:getFace("cfont", font_sz),
            bold    = not do_tbr and not do_pause,
            fgcolor = Blitbuffer.COLOR_BLACK,
            padding = 0,
        }
        require("common/utils").paintBadgeText(canvas, tw, bdg_x + bw / 2, bdg_y + rect_h / 2)
        tw:free()
    end
end

-- Render the library icon (circle border + library icon) centered on a white canvas.
-- Mirrors buildZenButtonBB sizing so the Home Folder page looks consistent.
local function buildHomeIconBB(avail_w)
    local ok_bb,  Blitbuffer = pcall(require, "ffi/blitbuffer")
    local ok_iw,  IconWidget = pcall(require, "ui/widget/iconwidget")
    local ok_dev, Device     = pcall(require, "device")
    if not (ok_bb and ok_iw and ok_dev) then return nil end
    local ok_u, utils = pcall(require, "common/utils")
    local Screen   = Device.screen
    local BTN_SZ   = Screen:scaleBySize(160)
    local BORDER   = Screen:scaleBySize(3)
    local ICO_SZ   = math.floor(BTN_SZ * 0.52)
    local canvas_h = BTN_SZ + Screen:scaleBySize(40)
    local canvas   = Blitbuffer.new(avail_w, canvas_h, Blitbuffer.TYPE_BB8)
    canvas:fill(Blitbuffer.COLOR_WHITE)
    local r  = math.floor(BTN_SZ / 2)
    local cx = math.floor(avail_w / 2)
    local cy = math.floor(canvas_h / 2)
    for dy = -r, r do
        local hw = math.floor(math.sqrt(r*r - dy*dy) + 0.5)
        if hw > 0 then canvas:paintRect(cx - hw, cy + dy, hw*2, 1, Blitbuffer.COLOR_BLACK) end
    end
    local ir = r - BORDER
    for dy = -ir, ir do
        local hw = math.floor(math.sqrt(ir*ir - dy*dy) + 0.5)
        if hw > 0 then canvas:paintRect(cx - hw, cy + dy, hw*2, 1, Blitbuffer.COLOR_WHITE) end
    end
    local icon_path = ok_u and utils.resolveIcon(_plugin_root .. "/icons/", "library")
    pcall(function()
        local ico = IconWidget:new{
            file   = icon_path or nil,
            icon   = icon_path and nil or "library",
            width  = ICO_SZ,
            height = ICO_SZ,
        }
        local isz = ico:getSize()
        ico:paintTo(canvas, cx - math.floor(isz.w / 2), cy - math.floor(isz.h / 2))
        ico:free()
    end)
    return canvas
end

-- White slot canvas with the widget centered. Content larger than the slot
-- (big UI scale) grows the canvas; the screen scales it back to fit.
-- content: visible size when the widget is a screen-sized centering container.
local function slotCanvas(Blitbuffer, slot_w, slot_h, widget, content)
    local sz = widget:getSize()
    content = content or sz
    local w, h = math.max(slot_w, content.w), math.max(slot_h, content.h)
    local canvas = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    canvas:fill(Blitbuffer.COLOR_WHITE)
    pcall(function()
        widget:paintTo(canvas, math.floor((w - sz.w) / 2), math.floor((h - sz.h) / 2))
    end)
    return canvas
end

-- Render a visual replica of the context menu dialog (ButtonDialog with cover header +
-- the real file-action buttons). cover_info is an optional entry from loadQuickstartCovers.
-- Returns a Blitbuffer (caller owns) or nil on error.
-- slot_w/slot_h are the QuickstartScreen image zone dimensions; canvas fills it 1:1.
local function buildContextMenuBB(slot_w, slot_h, cover_info)
    local ok_bb,  Blitbuffer  = pcall(require, "ffi/blitbuffer")
    local ok_dev, Device      = pcall(require, "device")
    local ok_bd,  ButtonDialog = pcall(require, "ui/widget/buttondialog")
    if not (ok_bb and ok_dev and ok_bd) then return nil end

    local Screen = Device.screen
    local _      = require("gettext")

    -- Dialog at 85% of slot width; canvas is the full slot so scale_factor=0 renders 1:1.
    local dlg_w = math.floor(slot_w * 0.85)

    -- Build the cover+title header (mirrors context_menu.lua's makeSideBySide).
    local header_widget
    pcall(function()
        local SizeR           = require("ui/size")
        local Font            = require("ui/font")
        local Geom            = require("ui/geometry")
        local FrameContainer  = require("ui/widget/container/framecontainer")
        local HorizontalGroup = require("ui/widget/horizontalgroup")
        local HorizontalSpan  = require("ui/widget/horizontalspan")
        local LeftContainer   = require("ui/widget/container/leftcontainer")
        local TextWidget      = require("ui/widget/textwidget")
        local VerticalGroup   = require("ui/widget/verticalgroup")
        local VerticalSpan    = require("ui/widget/verticalspan")
        local Widget          = require("ui/widget/widget")

        local border      = CoverUtils.BORDER_SIZE
        local gap         = Screen:scaleBySize(8)
        local avail_inner = dlg_w
            - 2 * (SizeR.border.window + SizeR.padding.button)
            - 2 * (SizeR.padding.default + SizeR.margin.default)
        local cover_max_w = Screen:scaleBySize(90)
        local cover_max_h = Screen:scaleBySize(140)
        local text_col_w  = math.max(avail_inner - cover_max_w - 2 * border - gap,
                                     Screen:scaleBySize(60))

        local cover_frame
        if cover_info then
            local ok_iw,  ImageWidget     = pcall(require, "ui/widget/imagewidget")
            local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
            if ok_iw and ok_bim then
                local _w, _h, sf = BookInfoManager.getCachedCoverSize(
                    cover_info.w, cover_info.h, cover_max_w, cover_max_h)
                cover_frame = FrameContainer:new{
                    padding    = 0,
                    bordersize = border,
                    ImageWidget:new{
                        image            = cover_info.bb,
                        image_disposable = false,
                        scale_factor     = sf,
                    },
                }
            end
        end
        if not cover_frame then
            cover_frame = FrameContainer:new{
                padding    = 0,
                bordersize = border,
                background = Blitbuffer.COLOR_LIGHT_GRAY,
                Widget:new{ dimen = Geom:new{ w = cover_max_w, h = cover_max_h } },
            }
        end

        local vstack = VerticalGroup:new{ align = "left" }
        table.insert(vstack, TextWidget:new{
            text      = (cover_info and cover_info.title) or _("Book Title"),
            face      = Font:getFace("cfont", 20),
            bold      = true,
            max_width = text_col_w,
        })
        if cover_info and cover_info.authors then
            table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(2) })
            table.insert(vstack, TextWidget:new{
                text      = cover_info.authors,
                face      = Font:getFace("cfont", 17),
                max_width = text_col_w,
            })
        end

        local framed_h = cover_max_h + 2 * border
        header_widget = LeftContainer:new{
            dimen = Geom:new{ w = avail_inner, h = framed_h },
            HorizontalGroup:new{
                align = "center",
                cover_frame,
                HorizontalSpan:new{ width = gap },
                vstack,
            },
        }
    end)

    local buttons = {
        {{ text = icons.details .. "  " .. _("Details"),                              align = "left", callback = function() end }},
        {{ text = icons.move .. "  " .. _("Move"),                                 align = "left", callback = function() end }},
        {{ text = icons.fav_add .. "  " .. _("Add to shelf") .. "  " .. icons.arrow_right, align = "left", callback = function() end }}, -- GZreader: Grimmory shelves
        {{ text = icons.read_status .. "  " .. _("Read status") .. "  " .. icons.arrow_right,       align = "left", callback = function() end }},
        {{ text = icons.edit .. "  " .. _("Edit") .. "  " .. icons.arrow_right,              align = "left", callback = function() end }},
    }

    local dialog = ButtonDialog:new{
        buttons        = buttons,
        width          = dlg_w,
        dismissable    = false,
        _added_widgets = header_widget and { header_widget } or nil,
    }

    return slotCanvas(Blitbuffer, slot_w, slot_h, dialog,
        dialog.movable and dialog.movable:getSize() or { w = 0, h = 0 })
end

local function buildQuickSettingsBB(slot_w, slot_h)
    local ok_bb, Blitbuffer = pcall(require, "ffi/blitbuffer")
    if not ok_bb then return nil end

    local build_preview = rawget(_G, "__ZEN_UI_BUILD_QUICK_SETTINGS_PREVIEW")
    if type(build_preview) ~= "function" then return nil end

    local ok_panel, panel = pcall(build_preview, slot_w)
    if not ok_panel or not panel then return nil end

    local ok_canvas, canvas = pcall(slotCanvas, Blitbuffer, slot_w, slot_h, panel)
    return ok_canvas and canvas or nil
end

local function buildPageBrowserBB(slot_w, slot_h)
    local build_preview = rawget(_G, "__ZEN_UI_BUILD_PAGE_BROWSER_PREVIEW")
    if type(build_preview) ~= "function" then return nil end
    local ok, bb = pcall(build_preview, slot_w, slot_h)
    return ok and bb or nil
end

-- Render the zen-mode quicksettings button (circle border + quick_zen icon) centered
-- on a white canvas. Returns a Blitbuffer (caller owns) or nil on error.
-- Compose a 1x3 horizontal strip of portrait covers.
-- Returns a Blitbuffer (caller owns) or nil on error.
local function buildMosaicBB(covers, avail_w)
    local ok_bb,  Blitbuffer  = pcall(require, "ffi/blitbuffer")
    local ok_iw,  ImageWidget = pcall(require, "ui/widget/imagewidget")
    local ok_dev, Device      = pcall(require, "device")
    if not (ok_bb and ok_dev) then return nil end
    local ok_font, Font       = pcall(require, "ui/font")
    local ok_tw,  TextWidget  = pcall(require, "ui/widget/textwidget")
    local Screen = Device.screen
    local night  = Screen.night_mode
    local PAD    = Screen:scaleBySize(8)
    local GAP    = Screen:scaleBySize(6)
    local cell_w = math.floor((avail_w - 2 * PAD - 2 * GAP) / 3)
    local cell_h = math.floor(cell_w * 3 / 2)
    local canvas = Blitbuffer.new(avail_w, cell_h + 2 * PAD, Blitbuffer.TYPE_BB8)
    canvas:fill(Blitbuffer.COLOR_WHITE)
    for i = 0, 2 do
        local cx = PAD + i * (cell_w + GAP)
        canvas:paintRect(cx, PAD, cell_w, cell_h, Blitbuffer.COLOR_GRAY_4)
        local c = covers[i + 1]
        if c and ok_iw then
            pcall(function()
                local iw = ImageWidget:new{
                    image                 = c.bb,
                    width                 = cell_w,
                    height                = cell_h,
                    scale_factor          = 0,
                    image_disposable      = false,
                    original_in_nightmode = false,
                }
                local isz = iw:getSize()
                iw:paintTo(canvas,
                    cx  + math.floor((cell_w - isz.w) / 2),
                    PAD + math.floor((cell_h - isz.h) / 2))
                iw:free()
            end)
            -- Pre-invert the cover cell; display's night-mode inversion restores original colors.
            if night then canvas:invertRect(cx, PAD, cell_w, cell_h) end
            -- Badge painted after inversion: display inverts it once, matching browser_cover_badges behavior.
            pcall(paintCoverBadge, canvas, Blitbuffer,
                ok_font and Font or nil, ok_tw and TextWidget or nil,
                Screen, cx, PAD, cell_w, c.progress, c.status)
        end
    end
    return canvas
end

-- Compose 2 list rows: cover thumbnail left + actual book details right.
-- Returns a Blitbuffer (caller owns) or nil on error.
local function buildListBB(covers, avail_w)
    local ok_bb,  Blitbuffer  = pcall(require, "ffi/blitbuffer")
    local ok_iw,  ImageWidget = pcall(require, "ui/widget/imagewidget")
    local ok_dev, Device      = pcall(require, "device")
    if not (ok_bb and ok_dev) then return nil end
    local ok_font, Font       = pcall(require, "ui/font")
    local ok_tw,  TextWidget  = pcall(require, "ui/widget/textwidget")
    local Screen    = Device.screen
    local night     = Screen.night_mode
    local PAD       = Screen:scaleBySize(8)
    local GAP       = Screen:scaleBySize(8)
    local INNER_GAP = Screen:scaleBySize(10)
    local thumb_w   = math.floor(avail_w * 0.28)
    local thumb_h   = math.floor(thumb_w * 3 / 2)
    local total_h   = 2 * thumb_h + GAP + 2 * PAD
    local canvas    = Blitbuffer.new(avail_w, total_h, Blitbuffer.TYPE_BB8)
    canvas:fill(Blitbuffer.COLOR_WHITE)
    local text_x = PAD + thumb_w + INNER_GAP
    local text_w = avail_w - text_x - PAD
    for i = 0, 1 do
        local ry = PAD + i * (thumb_h + GAP)
        canvas:paintRect(PAD, ry, thumb_w, thumb_h, Blitbuffer.COLOR_GRAY_4)
        local c = covers[i + 1]
        if c and ok_iw then
            pcall(function()
                local iw = ImageWidget:new{
                    image                 = c.bb,
                    width                 = thumb_w,
                    height                = thumb_h,
                    scale_factor          = 0,
                    image_disposable      = false,
                    original_in_nightmode = false,
                }
                local isz = iw:getSize()
                iw:paintTo(canvas,
                    PAD + math.floor((thumb_w - isz.w) / 2),
                    ry  + math.floor((thumb_h - isz.h) / 2))
                iw:free()
            end)
            if night then canvas:invertRect(PAD, ry, thumb_w, thumb_h) end
        end
        if ok_font and ok_tw then
            local ty = ry + Screen:scaleBySize(8)
            -- Title
            local title_str = (c and c.title and c.title ~= "") and c.title or "Unknown Title"
            local t_tw = TextWidget:new{
                text    = title_str,
                face    = Font:getFace("cfont", 17),
                bold    = true,
                width   = text_w,
                padding = 0,
            }
            t_tw:paintTo(canvas, text_x, ty)
            ty = ty + t_tw:getSize().h + Screen:scaleBySize(4)
            t_tw:free()
            -- Author
            local auth_str = (c and c.authors and c.authors ~= "") and c.authors or ""
            if auth_str ~= "" then
                local a_tw = TextWidget:new{
                    text    = auth_str,
                    face    = Font:getFace("cfont", 15),
                    width   = text_w,
                    padding = 0,
                }
                a_tw:paintTo(canvas, text_x, ty)
                ty = ty + a_tw:getSize().h + Screen:scaleBySize(4)
                a_tw:free()
            end
            -- Pages
            if c and c.pages and c.pages > 0 then
                local m_tw = TextWidget:new{
                    text    = c.pages .. " pages",
                    face    = Font:getFace("cfont", 14),
                    fgcolor = Blitbuffer.COLOR_DARK_GRAY,
                    width   = text_w,
                    padding = 0,
                }
                m_tw:paintTo(canvas, text_x, ty)
                m_tw:free()
            end
        else
            -- Fallback: gray placeholder bars
            canvas:paintRect(text_x, ry + math.floor(thumb_h * 0.25),
                math.floor(text_w * 0.55), Screen:scaleBySize(10), Blitbuffer.COLOR_LIGHT_GRAY)
            canvas:paintRect(text_x, ry + math.floor(thumb_h * 0.25) + Screen:scaleBySize(18),
                math.floor(text_w * 0.35), Screen:scaleBySize(8), Blitbuffer.COLOR_LIGHT_GRAY)
        end
        if i < 1 then
            canvas:paintRect(PAD, ry + thumb_h + math.floor(GAP / 2),
                avail_w - 2 * PAD, 1, Blitbuffer.COLOR_LIGHT_GRAY)
        end
    end
    return canvas
end

-- GZreader: the Bookshelf choice's preview: books on a shelf, spines out, the
-- picked one turned to show its cover (as gzreader_shelfview.lua draws them).
local SHELF_TITLES = {
    { title = "Emma", authors = "Jane Austen" }, { title = "Walden", authors = "Henry David Thoreau" },
    { title = "Persuasion", authors = "Jane Austen" }, { title = "Hamlet", authors = "William Shakespeare" },
    { title = "Moby Dick", authors = "Herman Melville" }, { title = "Middlemarch", authors = "George Eliot" },
    { title = "Dracula", authors = "Bram Stoker" }, { title = "Ivanhoe", authors = "Walter Scott" },
}
local function buildShelfBB(covers, avail_w)
    local ok_bb, Blitbuffer = pcall(require, "ffi/blitbuffer")
    local ok_sh, Sh = pcall(require, "modules/filebrowser/patches/home/widgets/shelf")
    local ok_dev, Device = pcall(require, "device")
    if not (ok_bb and ok_sh and ok_dev) then return nil end
    local Screen = Device.screen
    local S = function(v) return Screen:scaleBySize(v) end
    local PAD = S(8)
    local cell_w = math.floor((avail_w - 2 * PAD - 2 * S(6)) / 3)
    local area_h = math.floor(cell_w * 3 / 2)                       -- (the Tiles preview's height)
    local h = area_h + S(Sh.BOARD_H) + S(Sh.UNDER_H) + 2 * PAD
    local canvas = Blitbuffer.new(avail_w, h, Blitbuffer.TYPE_BB8)
    canvas:fill(Blitbuffer.COLOR_WHITE)
    local board_y = PAD + area_h
    Sh.paintBoard(canvas, PAD, board_y, avail_w - 2 * PAD)
    -- the turned book: a cover (the first one here, else a plain one)
    local cover_h = math.floor(area_h * 0.86)
    local cover_w = math.floor(cover_h * 2 / 3)
    local spans, x, i = {}, PAD + S(6), 1
    local picked_at = 3
    local right = avail_w - PAD - S(6)
    while x < right do
        if i == picked_at then
            local cx, cy = x, board_y - cover_h - S(Sh.PAGES)
            local c = covers and covers[1]
            local face = { paintTo = function(_self, bb, px, py)
                bb:paintRect(px, py, cover_w, cover_h, Blitbuffer.gray(0.55))
                if c and c.bb then
                    pcall(function()
                        local iw = require("ui/widget/imagewidget"):new{ image = c.bb, width = cover_w, height = cover_h,
                            scale_factor = 0, image_disposable = false, original_in_nightmode = false }
                        local isz = iw:getSize()
                        iw:paintTo(bb, px + math.floor((cover_w - isz.w) / 2), py + math.floor((cover_h - isz.h) / 2))
                        iw:free()
                    end)
                end
            end }
            if x + cover_w + S(Sh.PAGES) + S(5) > right then break end
            Sh.paintBook(canvas, face, cx, cy, cover_w, cover_h)
            x = x + cover_w + S(Sh.PAGES) + S(10)
        else
            local book = SHELF_TITLES[((i - 1) % #SHELF_TITLES) + 1]
            local look = Sh.look({ title = book.title, path = book.title }, area_h)
            if x + look.w > right then break end
            local ok_sp = pcall(function()
                local sp = Sh.newSpine({ title = book.title, authors = book.authors, path = book.title }, look.w, look.h, look.shade)
                sp:paintTo(canvas, x, board_y - look.h)
            end)
            if not ok_sp then canvas:paintRect(x, board_y - look.h, look.w, look.h, Blitbuffer.gray(look.shade or 0.5)) end
            spans[#spans + 1] = { x = x, w = look.w, h = look.h }
            x = x + look.w
        end
        i = i + 1
    end
    pcall(Sh.paintDepth, canvas, board_y, spans)
    if Screen.night_mode then canvas:invertRect(0, 0, avail_w, h) end
    return canvas
end

-- GZreader: the sleep screen choices' previews: a small screen, as the Kindle
-- would show it asleep.
local function buildSleepBB(kind, covers, w, h)
    local ok_bb, Blitbuffer = pcall(require, "ffi/blitbuffer")
    local ok_iw, ImageWidget = pcall(require, "ui/widget/imagewidget")
    if not (ok_bb and ok_iw) then return nil end
    local canvas = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    local dark = kind == "cover_black" or kind == "zen_black"
    canvas:fill(dark and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE)
    local function put(opts, fw, fh)
        pcall(function()
            opts.width, opts.height, opts.scale_factor = fw, fh, 0
            opts.original_in_nightmode = false
            local iw = ImageWidget:new(opts)
            local isz = iw:getSize()
            iw:paintTo(canvas, math.floor((w - isz.w) / 2), math.floor((h - isz.h) / 2))
            iw:free()
        end)
    end
    local c = covers and covers[1]
    if kind == "auto" or kind == "cover_black" then
        if c and c.bb then
            put({ image = c.bb, image_disposable = false }, w, h)
        else
            local cw = math.floor(w * 0.7)
            local ch = math.min(h, math.floor(cw * 3 / 2))
            canvas:paintRect(math.floor((w - cw) / 2), math.floor((h - ch) / 2), cw, ch, Blitbuffer.gray(0.55))
        end
    elseif kind == "zen_white" or kind == "zen_black" then
        local utils = require("common/utils")
        local f = utils.resolveLocalIcon(_plugin_root .. "/icons/", kind == "zen_white" and "zen_cover" or "zen_cover_light")
        if f then put({ file = f, alpha = true }, math.floor(w * 0.8), math.floor(h * 0.8)) end
    else -- keep: what's set now
        local ok_f, Font = pcall(require, "ui/font")
        local ok_t, TextWidget = pcall(require, "ui/widget/textwidget")
        if ok_f and ok_t then
            local tw = TextWidget:new{ text = "…", face = Font:getFace("cfont", 28), padding = 0 }
            local sz = tw:getSize()
            tw:paintTo(canvas, math.floor((w - sz.w) / 2), math.floor((h - sz.h) / 2))
            tw:free()
        end
    end
    local Screen = require("device").screen
    if Screen.night_mode then canvas:invertRect(0, 0, w, h) end
    return canvas
end

-- ---------------------------------------------------------------------------
-- ctx = { plugin = <ZenOS plugin>, config = <config table> }
-- ---------------------------------------------------------------------------

function M.build_accent_page(ctx)
    if not Accent.isSupported() then return nil end
    local config = ctx.config
    local hex = Accent.hex(config, false)
    local picker = {
        hex = hex == "#000000" and "#3399FF" or hex,
        opacity = Accent.opacity(config, false),
    }
    picker.callback = function(color, opacity)
        picker.hex, picker.opacity = color, opacity
        config.accent_enabled = true
        config.accent_color = color
        config.accent_opacity = opacity
        ConfigManager.save(config)
        local settings_apply = require("modules/settings/zen_settings_apply")
        settings_apply.refresh_navbar_on_menu_close()
        local home = require("common/shared_state").get(ctx.plugin, "home")
        if home and home.rebuildActive then
            settings_apply.defer_until_settings_close("home_rebuild", home.rebuildActive)
        end
        local UIManager = require("ui/uimanager")
        UIManager:setDirty("all", require("common/ui/refresh")())
    end
    return {
        title = _("Accent color"),
        description = _("Choose an accent color for buttons, sliders, and navigation."),
        color_picker = picker,
    }
end

-- Grimmory build: first setup page connects the Kindle to Grimmory.
-- The choice runs when the user presses Next; the pairing screen opens on top
-- of the guide and the guide continues once pairing finishes or is cancelled.
-- GZreader: a Kindle with a speaker or headphone jack (music, audiobooks)
local function gz_audio()
    local ok, Touch = pcall(require, "gzreader_touch")
    return ok and Touch.audio() or false
end

-- GZreader: a list without the entries left out (false)
local function gz_compact(t)
    local out = {}
    for i = 1, table.maxn(t) do if t[i] then out[#out + 1] = t[i] end end
    return out
end

local function grimmoryPlugin(ctx)
    local ui = ctx and ctx.plugin and ctx.plugin.ui
    local g = ui and ui.gzreader
    if type(g) ~= "table" then
        local ok, FileManager = pcall(require, "apps/filemanager/filemanager")
        local fm = ok and type(FileManager) == "table" and FileManager.instance
        g = type(fm) == "table" and fm.gzreader or nil
    end
    return type(g) == "table" and g or nil
end

local function grimmoryState(ctx)
    -- Pages are built during ZenOS's init, before FileManager.instance is set;
    -- the UI under construction (ctx.plugin.ui) already has grimmory registered
    -- because plugins load in path order and "gzreader" sorts before "zenos".
    local ui = ctx and ctx.plugin and ctx.plugin.ui
    local g = ui and ui.gzreader
    if type(g) ~= "table" then
        local ok, FileManager = pcall(require, "apps/filemanager/filemanager")
        local fm = ok and type(FileManager) == "table" and FileManager.instance
        g = type(fm) == "table" and fm.gzreader or nil
    end
    if type(g) ~= "table" or type(g.api) ~= "table" then return nil end
    if not g then return nil end
    local paired = g.api and g.api:isPaired()
    -- GZreader: anything this Kindle could send to another GZreader
    local st = g.store or {}
    local connected_any = paired or (st.memos or {}).token ~= nil or (st.caldav or {}).password ~= nil
        or #(st.calendar_feeds or {}) > 0
    return { paired = paired, username = g.store and g.store.username, connected_any = connected_any }
end

local function sendGrimmoryEvent(name)
    local UIManager = require("ui/uimanager")
    local Event = require("ui/event")
    UIManager:scheduleIn(0.4, function()
        UIManager:broadcastEvent(Event:new(name))
    end)
end

local function buildGrimmoryPage(ctx)
    local state = grimmoryState(ctx)
    if not state then return nil end
    -- GZreader: no Wi-Fi (Kindle 2, DX): set up and sync from a page on a computer
    local okn, Net = pcall(require, "gzreader_net")
    if okn and type(Net) == "table" and Net.usb == true then
        return {
            title       = _("Sync with a computer"),
            icon_file   = _plugin_root .. "/icons/usb.svg",
            description = _("This Kindle has no Wi‑Fi. Books, audiobooks, notes and calendars come from a page on a computer:") .. "\n"
                .. _("1. Menu → Sync → Connect to computer, and plug the Kindle in.") .. "\n"
                .. _("2. Open 9retirement6irk.github.io/GZreader/sync in Chrome or Edge.") .. "\n"
                .. _("3. Connect Grimmory there and press Sync.") .. "\n"
                .. _("Later: Menu → Sync with computer."),
        }
    end
    -- GZreader: first, how to set up: with a phone (the setup page: every
    -- connection is made there) or on this device (the page after it asks which
    -- services, gzreader_setupdevice.lua; a list of them opens after the guide,
    -- each connected by typing). What was chosen happens when the guide ends.
    local g = grimmoryPlugin(ctx)
    local okS, Setup = pcall(require, "gzreader_setupdevice")
    if not okS or type(Setup) ~= "table" then Setup = nil end
    local current = (state.paired and type(g.backend) == "function" and g:backend()) or nil
    local saved = type(g.store) == "table" and g.store.book_source or nil
    local mode = current or saved or "grimmory"
    local way = state.paired and "keep" or "phone"
    local after -- the event sent when the guide ends
    local how
    local connect = {}
    local fillSync, fillRecent

    local function fillConnect()
        local touch = require("device"):isTouchDevice()
        connect.choice_type, connect.choices, connect.on_toggle = nil, nil, nil
        if way == "device" and Setup then
            connect.title = _("What do you want to set up?")
            connect.description = _("Tick the services you use. When this guide ends, a list of them opens: pick each one to type its address and sign in.") .. "\n"
                .. T(_("%1 and %2 are both book servers: tick one."), "Grimmory", "BookOrbit")
            connect.choice_type = "checkbox"
            connect.choices = Setup.choices(g)
            connect.on_toggle = function(sel, id) return Setup.exclusive(sel, id) end
        elseif way == "phone" then
            connect.title = _("Set up with your phone")
            connect.description = _("When this guide ends, a QR code shows. Scan it with your phone, or open this Kindle's address in any browser on the same Wi‑Fi: the page connects your book server, Notes, Calendar and the rest, and sends books.") .. "\n"
                .. (touch and _("Later: swipe down → Connect.") or _("Later: Menu → Send books."))
        elseif way == "keep" then
            connect.title = _("Already connected")
            connect.description = T(_("This Kindle stays connected as %1. Add or change connections in Settings → Accounts and services."), state.username or "?")
        else
            connect.title = _("Set up later")
            connect.description = _("Nothing is connected for now. When you're ready: Settings → Accounts and services, or run this guide again from Settings → General → Setup Guide.")
        end
        connect.reset_selection = true -- (the screen takes the new ticks when it shows the page)
    end
    fillConnect()
    connect.on_apply = function(sel)
        after = nil
        if way == "device" and Setup then
            local tabs = Setup.apply(g, sel)
            -- the Tabs page later in the guide: its ticks follow (Notes, Calendar, Music, House, Recipes)
            local tabs_page = how and how.tabs_page
            if type(tabs_page) == "table" and type(tabs_page.choices) == "table" then
                for _i, choice in ipairs(tabs_page.choices) do
                    if tabs[choice.id] ~= nil then choice.checked = tabs[choice.id] end
                end
                tabs_page.reset_selection = true
            end
            mode = Setup.bookSource(sel)
            if fillSync then fillSync() end
            if fillRecent then fillRecent() end
            if #Setup.ticked(sel) > 0 then after = "GzSetupOnDevice" end
        elseif way == "phone" then
            after = (mode == "bookorbit" and "BookOrbitPair") or (mode == "local" and "GzSendBooksPage") or "GrimmoryPair"
        end
    end

    -- GZreader: Home's "Recently read on every device" (common/gz_server_recent): asked
    -- with a book server; on its own, a note that it comes with one
    local Recent = require("common/gz_server_recent")
    local recent = Recent.available() and { choice_type = "radio", gz_server_recent = true } or nil
    fillRecent = function()
        if not recent then return end
        local server = mode == "bookorbit" and "BookOrbit" or "Grimmory"
        recent.title = _("Recently read on every device")
        if mode == "local" then
            recent.description = _("Home can also show the books and audiobooks you're in the middle of on your other devices, when this Kindle is connected to a book server (Grimmory or BookOrbit). Turn it on later in Settings → Home and tabs → Home → Widgets → Featured book.")
            recent.choices = {
                { id = "recent_off", text = _("Not now"), checked = true },
                { id = "recent_on", text = _("Show them once a server is connected"), checked = false },
            }
        else
            recent.description = T(_("Home's current book and its shelf can also show the books and audiobooks you're in the middle of on your phone, the web reader or another Kindle, from %1, newest first. Ones that aren't on this Kindle get a small arrow; a tap offers the download. Audiobooks show as cassettes. Fetched only when Wi‑Fi is already on."), server)
                .. "\n" .. _("Change it later in Settings → Home and tabs → Home → Widgets → Featured book.")
            recent.choices = {
                { id = "recent_on", text = _("Yes, show what I read everywhere"), checked = true },
                { id = "recent_off", text = _("Only what I read on this Kindle"), checked = false },
            }
        end
        recent.reset_selection = true
    end
    fillRecent()
    if recent then
        recent.on_apply = function(sel)
            if sel["recent_on"] then Recent.set(true) elseif sel["recent_off"] then Recent.set(false) end
        end
    end

    -- (the guide's later page about sync says what's true for the answer: build_install_pages gives it)
    fillSync = function()
        local page = how and how.sync_page
        if type(page) ~= "table" then return end
        if mode == "bookorbit" then
            page.title = _("Books from BookOrbit")
            local ok_note, note = pcall(function() return require("gzreader_bookorbit").note() end)
            page.description = _("Your BookOrbit books are in the Catalog tab.") .. "\n\n"
                .. (ok_note and type(note) == "string" and note or _("You can browse and download your books."))
        elseif mode == "local" then
            page.title = _("Your books")
            page.description = _("Books you send from your browser are kept on this Kindle, and keep their place and bookmarks here.") .. "\n\n"
                .. _("Got a book server later? Connect it in Settings → Accounts and services → Books.")
        else
            page.title, page.description = page.grimmory_title or page.title, page.grimmory_description or page.description
        end
    end
    how = {
        fill_sync   = fillSync,
        -- (the guide's last page calls it: what was chosen happens then)
        finish      = function()
            if after then sendGrimmoryEvent(after) end
            after = nil
        end,
        title       = _("Set up GZreader"),
        description = _("GZreader shows what's on your own servers: books, audiobooks, music, notes, calendars, photos, your house. How do you want to connect them?") .. "\n"
            .. _("With your phone, a page there does the typing. On this device, you tick the services you use and type each one's address here."),
        choice_type = "radio",
        choices     = gz_compact({
            state.paired and { id = "keep", text = T(_("Keep what's connected (%1)"), state.username or "?"), checked = true } or false,
            { id = "phone", text = _("Set up with my phone"), checked = not state.paired },
            Setup and { id = "device", text = _("Set up on this device"), checked = false } or false,
            { id = "skip", text = _("Skip for now"), checked = false },
        }),
        on_apply    = function(sel)
            local picked = (sel["device"] and "device") or (sel["skip"] and "skip") or (sel["keep"] and "keep") or "phone"
            if picked ~= way then
                way = picked
                fillConnect()
            end
        end,
    }
    return how, connect, recent
end

-- books: { title, authors } rows for the preview; filled when the covers are loaded.
function M.build_ui_font_page(ctx, books)
    local config = ctx.config
    return {
        title = _("Interface Font Size"),
        description = _("Text size for your library, menus and book details."),
        embed = function(opts)
            local cfg = LibraryFontPath.ensureConfig(config)
            local LibraryFont = require("modules/filebrowser/patches/library_font")
            local TextWidget = require("ui/widget/textwidget")
            local VerticalGroup = require("ui/widget/verticalgroup")
            local gap = require("device").screen:scaleBySize(12)
            opts.size = { value = cfg.font_size, default = require("config/defaults").library_font.font_size,
                min = 10, max = 40, step = 1 }
            opts.preview = function(size, _family, width, height)
                local rows, used = VerticalGroup:new{ align = "left" }, 0
                for _i, book in ipairs(#books > 0 and books or {{ title = _("Book Title"), authors = _("Author") }}) do
                    -- Library list proportions: title 16 and author 13 at the default size of 18.
                    local row = VerticalGroup:new{ align = "left",
                        TextWidget:new{ text = book.title, bold = true, max_width = width,
                            face = LibraryFont.getFace(size * 16 / 18 + 0.5) },
                        TextWidget:new{ text = book.authors, max_width = width,
                            face = LibraryFont.getFace(size * 13 / 18 + 0.5) },
                        require("ui/widget/verticalspan"):new{ width = gap } }
                    local row_h = row:getSize().h
                    if used > 0 and used + row_h > height then
                        row:free()
                        break
                    end
                    rows[#rows + 1] = row
                    used = used + row_h
                end
                return rows
            end
            opts.on_apply = function(size)
                cfg.font_size = size
                require("modules/settings/sections/interface_settings").saveLibraryFont(config, ctx.plugin)
            end
            return require("common/quickstart/font_page"):new(opts)
        end,
    }
end

function M.build_reader_font_page()
    local ok_cre, CreDocument = pcall(require, "document/credocument")
    if not ok_cre then return nil end
    return {
        title = _("Reading Font"),
        description = _("Applies to every book, replacing the font each book had saved."),
        embed = function(opts)
            local ReaderFont = require("common/reader_font")
            local zen_family, zen_size = ReaderDefaults.font() -- registers the bundled font before faces are listed
            local ok_engine, cre = pcall(CreDocument.engineInit, CreDocument)
            local faces = ok_engine and type(cre) == "table" and cre.getFontFaces and cre.getFontFaces() or {}
            local sample = require("common/quickstart/book_sample").get()
            local family = G_reader_settings:readSetting("cre_font") or CreDocument.default_font
            local size = G_reader_settings:readSetting("copt_font_size")
                or G_defaults:readSetting("DCREREADER_CONFIG_DEFAULT_FONT_SIZE")
            local function face(name, face_size)
                return ReaderFont.getFace(ReaderFont.resolve(name), face_size)
                    or require("ui/font"):getFace("cfont", face_size)
            end
            -- KOReader's preset range on the slider, its fine-tune range for exact values.
            opts.size = { value = size, default = zen_size, min = 12, max = 44, limit = 255, step = 0.5 }
            opts.family = #faces > 0 and { value = family, default = zen_family or family, choose = function(anchor, current, set)
                local items = {}
                for _i, name in ipairs(faces) do
                    items[#items + 1] = { text = name, checked = name == current, face = face(name, 24),
                        callback = function() set(name) end }
                end
                require("modules/menu/reader_controls/menus").fontMenu(items, anchor)
            end } or nil
            opts.preview = function(font_size, font_family, width, height)
                return require("ui/widget/textboxwidget"):new{
                    text = sample, face = face(font_family or family, font_size), width = width, height = height,
                    justified = true, height_adjust = true, height_overflow_show_ellipsis = true,
                }
            end
            opts.on_apply = function(font_size, font_family)
                -- Saved as defaults: reader_default_sync makes every book follow them.
                if font_size ~= size then G_reader_settings:saveSetting("copt_font_size", font_size) end
                if font_family and font_family ~= family then
                    G_reader_settings:saveSetting("cre_font", font_family)
                end
                size, family = font_size, font_family or family
            end
            return require("common/quickstart/font_page"):new(opts)
        end,
    }
end

function M.build_scaling_page(ctx)
    local config = ctx.config
    local completed = type(config._meta) == "table" and config._meta.quickstart_completed == true
    return {
        title       = _("Scaling"),
        description = _("Font sizes set by hand can end up too small or too large, most of all on low-DPI screens.") .. "\n\n"
            .. _("Automatic scaling lets ZenOS size text for your screen. It resets the custom font sizes of Home, book strip controls, widgets and bars. You can still adjust each one afterwards."),
        choice_type = "radio",
        choices     = {
            { id = "auto", text = _("Use automatic scaling and font sizes"), checked = not completed },
            { id = "keep", text = _("Keep my font sizes"),                   checked = completed },
        },
        on_apply = function(sel)
            if not sel["auto"] or not require("common/auto_font_sizes").apply(config) then return end
            require("modules/settings/sections/interface_settings").saveLibraryFont(config, ctx.plugin)
            require("modules/settings/zen_settings_apply").refresh_navbar_on_menu_close()
        end,
    }
end

function M.build_install_pages(ctx)
    local config = ctx.config
    local plugin = ctx.plugin

    local function save_zen_config()
        ConfigManager.save(config)
    end

    local function save_and_apply(feature)
        save_zen_config()
        local ok, apply_mod = pcall(require, "modules/settings/zen_settings_apply")
        if ok and type(apply_mod.apply_feature_toggle) == "function" then
            apply_mod.apply_feature_toggle(plugin, feature, config.features[feature] == true)
        end
    end

    -- Load screensaver presets once
    local builtin_presets = {}
    pcall(function()
        local bp_mod = require("config/screensaver_presets")
        if type(bp_mod.get) == "function" then
            builtin_presets = bp_mod.get(_plugin_root .. "/icons/")
        end
    end)

    -- -----------------------------------------------------------------------
    -- Setting appliers
    -- -----------------------------------------------------------------------

    local function apply_screensaver_preset(preset)
        if type(preset) ~= "table" then return end
        local simple_keys = {
            "screensaver_type",
            "screensaver_img_background",
            "screensaver_document_cover",
            "screensaver_stretch_limit_percentage",
        }
        for _i, k in ipairs(simple_keys) do
            if preset[k] ~= nil then
                G_reader_settings:saveSetting(k, preset[k])
            end
        end
        -- "cover" uses the last book's cover; stale document_cover paths are irrelevant
        -- and confusing, so clear the setting when switching to this type.
        if preset.screensaver_type == "cover" then
            G_reader_settings:delSetting("screensaver_document_cover")
        end
        if preset.screensaver_show_message ~= nil then
            if preset.screensaver_show_message then
                G_reader_settings:makeTrue("screensaver_show_message")
            else
                G_reader_settings:makeFalse("screensaver_show_message")
            end
        end
        if preset.screensaver_stretch_images ~= nil then
            if preset.screensaver_stretch_images then
                G_reader_settings:makeTrue("screensaver_stretch_images")
            else
                G_reader_settings:makeFalse("screensaver_stretch_images")
            end
        end
    end


    -- -----------------------------------------------------------------------
    -- Choice defaults (read current config so defaults feel intentional)
    -- -----------------------------------------------------------------------

    local show_tabs = (type(config.navbar) == "table" and type(config.navbar.show_tabs) == "table")
        and config.navbar.show_tabs or {}
    local quickstart_completed = type(config._meta) == "table"
        and config._meta.quickstart_completed == true

    local is_12h = true
    local raw_12h = G_reader_settings:readSetting("twelve_hour_clock")
    if raw_12h ~= nil then
        is_12h = raw_12h ~= false
    end

    -- -----------------------------------------------------------------------
    -- Page table
    -- -----------------------------------------------------------------------

    -- GZreader: a Kindle with a keyboard (Kindle 2, DX, 3), a 5-way and no
    -- keyboard (Kindle 4) or a touch screen (Kindle Touch, Paperwhite)
    local Dev = require("device")
    local has_keys = Dev:hasKeyboard()
    local touch = Dev:isTouchDevice()
    local dpad = not touch and not has_keys
    local legacy_clock = not touch -- (the Kindle 2, DX, 3 and 4 keep their clock in UTC)

    local pages = {
        -- 1. Welcome (static)
        {
            title       = "Welcome to GZreader",
            icon        = "_zen_quickstart",
            description = "Grimmory + ZenOS + KOReader.\n\n" .. _("Your Grimmory library on your Kindle: download books, read them, and keep your place and bookmarks in sync.") .. "\n\n"
                .. (touch and _("Tap to choose; tap Next to continue.")
                    or _("Use the 5-way to choose and press it to continue.")),
        },

        -- 2. Library View (INTERACTIVE — radio)
        {
            title       = _("Library View"),
            choice_type = "radio",
            choices     = {
                -- GZreader: books on bookshelves (common/gz_view.lua) first
                { id = "bookshelf", text = _("Bookshelf - spines on shelves"), checked = true },
                { id = "mosaic", text = _("Tiles - large cover thumbnails"),      checked = false },
                { id = "list",   text = _("List - detailed titles and metadata"), checked = false },
            },
            on_apply = function(sel)
                if sel["bookshelf"] then require("common/gz_view").set("bookshelf")
                elseif sel["mosaic"] then require("common/gz_view").set("mosaic_image")
                elseif sel["list"]   then require("common/gz_view").set("list_image_meta")
                end
            end,
        },

        -- 3. Tabs (INTERACTIVE — checkbox). GZreader: every tab there is, as a grid of
        -- tiles with the tabs' own icons (the owner, 2026-12-01: Downloads, the Catalog,
        -- House and Recipes weren't on the list); `gz_tabs_page` marks it for the pages
        -- before it (the services ticked tick their tabs here).
        (function()
            -- { id, label, icon (an icon name, as the tab bar's), on unless turned off }
            local TABS = gz_compact({
                { "home",          _("Home"),        "home",            true },
                { "books",         _("Downloads"),   "tab_downloaded",  true },
                { "ct_grimmory",   _("Catalog"),     "library",         true },
                { "ct_notes",      _("Notes"),       "notes",           true },
                { "ct_calendar",   _("Calendar"),    "tab_calendar",    true },
                { "ct_house",      _("House"),       "tab_house" },
                { "ct_recipes",    _("Recipes"),     "tab_recipes" },
                -- (Kindles with audio only)
                gz_audio() and { "ct_music", _("Music"), "tab_music" } or false,
                gz_audio() and { "ct_audiobooks", _("Audiobooks"), "tab_audiobooks" } or false,
                gz_audio() and { "ct_podcasts", _("Podcasts"), "tab_podcasts" } or false,
                -- (GZreader: the game board and the daily paper as tabs)
                { "ct_games",      _("Games"),       "tab_games" },
                { "ct_paper",      _("Paper"),       "tab_news" },
                { "continue",      _("Continue"),    "tab_continue" },
                { "history",       _("History"),     "tab_history" },
                { "favorites",     _("Favorites"),   "tab_favorites" },
                { "collections",   _("Collections"), "tab_collections" },
                { "authors",       _("Authors"),     "tab_authors" },
                { "series",        _("Series"),      "tab_series" },
                { "to_be_read",    _("To Be Read"),  "tab_to_be_read" },
                { "search",        _("Search"),      "appbar.search" },
                { "stats",         _("Stats"),       "tab_stats" },
            })
            local choices, ids = {}, {}
            for _i, t in ipairs(TABS) do
                local on = show_tabs[t[1]]
                if t[4] then on = on ~= false else on = on == true end
                choices[#choices + 1] = { id = t[1], text = t[2], icon = t[3], checked = on }
                ids[#ids + 1] = t[1]
            end
            return {
                title          = _("Tabs"),
                description    = _("Tap the tabs you want along the bottom, seven at most. Change them anytime in Settings → Home and tabs → Tab bar."),
                choice_type    = "checkbox",
                choice_layout  = "icons",
                gz_tabs_page   = true,
                max_selections = 7, -- the bar holds 7, and every tab is on this page
                choices        = choices,
                on_apply = function(sel)
                    if type(config.navbar) ~= "table" then config.navbar = {} end
                    if type(config.navbar.show_tabs) ~= "table" then config.navbar.show_tabs = {} end
                    for _i, id in ipairs(ids) do
                        config.navbar.show_tabs[id] = sel[id] == true
                    end
                    -- a tab turned on here must be in the tab list to show
                    if type(config.navbar.tab_order) == "table" then
                        local listed = {}
                        for _i, id in ipairs(config.navbar.tab_order) do listed[id] = true end
                        for _i, id in ipairs(ids) do
                            if sel[id] == true and not listed[id] then table.insert(config.navbar.tab_order, id) end
                        end
                    end
                    save_and_apply("navbar")
                end,
            }
        end)(),

        -- 4. GZreader: keyboard (static) / 5-way / touch
        dpad and {
            title       = _("Your 5-way and buttons"),
            icon_file   = _plugin_root .. "/icons/fiveway.svg",
            icon_size   = 150,
            description = _("5-way: move, press to pick. Down from Home: the tabs.") .. "\n"
                .. _("Menu: the quick panel and options.") .. "\n"
                .. _("Back: Home. Page keys: turn pages."),
        } or not has_keys and {
            title       = _("Using GZreader"),
            icon_file   = _plugin_root .. "/icons/touch.svg",
            icon_size   = 150,
            description = _("Swipe down from the top: the quick panel.") .. "\n"
                .. _("Hold a book: its options.") .. "\n"
                .. _("While reading, tap the top for the menu."),
        } or {
            title       = _("Your keyboard"),
            icon_file   = _plugin_root .. "/icons/keyboard.svg",
            icon_size   = 150,
            description = _("Z X C V B: the tabs") .. "\n"
                .. _("Q W E …: pick an item in a list") .. "\n"
                .. _("Menu: the Reading menu (hold: page browser)") .. "\n"
                .. _("Shift + Sym: read aloud") .. "\n"
                .. _("Back: Home"),
        },

        -- 4b. GZreader: sync (static)
        {
            title       = _("Synced with Grimmory"),
            gz_sync_page = true, -- (retitled for BookOrbit or no server: buildGrimmoryPage's fillSync)
            icon_file   = _plugin_root .. "/icons/library.svg",
            icon_size   = 120,
            description = _("Books from the Catalog tab keep their place and bookmarks in sync with Grimmory and your other devices.") .. "\n\n"
                .. _("Offline? It syncs when you're back online."),
        },

        -- 6. Sleep Screen (INTERACTIVE — tiles with previews)
        {
            title         = _("Sleep Screen"),
            description   = _("While reading: the book's cover. Elsewhere: a picture from the screensavers folder, or one of these."),
            choice_type   = "radio",
            choice_layout = "tiles",
            choices       = gz_compact({
                { id = "gz_auto",     text = _("Cover or screensavers"), checked = not quickstart_completed, preview = "auto" },
                { id = "cover_black", text = _("Last book's cover"),     checked = false, preview = "cover_black" },
                { id = "zen_white",   text = _("GZ logo, white"),            checked = false, preview = "zen_white" },
                { id = "zen_black",   text = _("GZ logo, black"),            checked = false, preview = "zen_black" },
                quickstart_completed and { id = "keep", text = _("Keep current"), checked = true, preview = "keep" } or false,
            }),
            on_apply = function(sel)
                if sel["keep"] then return end
                if sel["gz_auto"] then
                    G_reader_settings:makeTrue("gzreader_sleep_auto")
                    G_reader_settings:makeFalse("screensaver_show_message")
                    pcall(PresetStore.setActivePreset, "screensaver", nil)
                    pcall(function()
                        local lfs = require("libs/libkoreader-lfs")
                        if require("device"):isKindle() and not lfs.attributes("/mnt/us/screensavers", "mode") then
                            lfs.mkdir("/mnt/us/screensavers")
                        end
                    end)
                    return
                end
                G_reader_settings:makeFalse("gzreader_sleep_auto")
                local preset
                if     sel["cover_black"] then preset = builtin_presets[1]
                elseif sel["zen_white"]   then preset = builtin_presets[2]
                elseif sel["zen_black"]   then preset = builtin_presets[4]
                end
                if preset then
                    apply_screensaver_preset(preset)
                    PresetStore.saveSettings("screensaver", preset)
                    PresetStore.setActivePreset("screensaver", preset.name)
                end
            end,
        },

        -- 7. Time Format (INTERACTIVE — radio)
        {
            title       = _("Time Format"),
            description = _("Which time format do you prefer?") .. (legacy_clock and ("\n"
                .. _("This Kindle keeps its clock in UTC: set your time zone in Settings → General → Time and date.")) or ""),
            choice_type = "radio",
            choices     = {
                { id = "12h", text = _("12-hour  (3:30 PM)"), checked = is_12h      },
                { id = "24h", text = _("24-hour  (15:30)"),   checked = not is_12h  },
            },
            on_apply = function(sel)
                if sel["12h"] then
                    G_reader_settings:makeTrue("twelve_hour_clock")
                elseif sel["24h"] then
                    G_reader_settings:makeFalse("twelve_hour_clock")
                end
            end,
        },

        -- GZreader: automatic debug reports (off unless chosen; GZreader
        -- sends no usage statistics after 1.28.1: gzreader_remote.lua)
        {
            title       = _("Debug Reports"),
            gz_debug_reports = true,
            description = _("When something goes wrong (an error, a freeze, a crash), GZreader can tell its developer by itself, while Wi‑Fi is on.") .. "\n"
                .. _("Reports have GZreader's version, the Kindle model and lines from its log, which can name a book or file. Never passwords, tokens or what you type."),
            choice_type = "radio",
            choices     = (function()
                local okr, R = pcall(require, "gzreader_remote")
                local on = okr and type(R) == "table" and type(R.setting) == "function" and R.setting() == true
                return {
                    { id = "on",  text = _("Send debug reports automatically"), checked = on },
                    { id = "off", text = _("Don't send them"),                  checked = not on },
                }
            end)(),
            on_apply = function(sel)
                local v
                if sel["on"] then v = true elseif sel["off"] then v = false else return end
                local okr, R = pcall(require, "gzreader_remote")
                if okr and type(R) == "table" and type(R.setSetting) == "function" then R.setSetting(v)
                else G_reader_settings:saveSetting("gzreader_debug_reports", v) end
            end,
        },

        -- Finale. (GZreader: the reading defaults (font, margins, contrast…)
        -- the "Reader" page offered are applied here on a first setup; until
        -- 1.23.13 that page asked, with them chosen already.)
        {
            title       = _("You're All Set"),
            icon        = "_zen_quickstart",
            finale      = true,
            description = _("The best interface is the one you forget is there.\nNow go get lost in a good book."),
            on_apply    = function()
                if quickstart_completed then return end
                if type(config._meta) ~= "table" then config._meta = {} end
                local applied = ReaderDefaults.apply(G_reader_settings, config)
                config._meta.reader_defaults_apply_on_next_open = applied ~= true
                save_and_apply("reader_top_status_bar")
            end,
        },
    }

    -- GZreader: not ZenOS 4.4's Scaling, Interface Font Size and Reading Font
    -- pages: automatic scaling resets the sizes GZreader sets (they're as
    -- Font:getFace takes them, common/ui/scale.lua), and the guide is
    -- GZreader's own. (M.build_scaling_page and the two font pages are kept
    -- for a later look, unused.)
    local sample_books = {}
    local accent_page = M.build_accent_page(ctx)
    if accent_page then table.insert(pages, 3, accent_page) end

    -- GZreader: a Kindle without Wi-Fi can't send debug reports by itself
    -- (Send diagnostic log to the developer goes at the next sync there)
    local okn, Net = pcall(require, "gzreader_net")
    if okn and type(Net) == "table" and Net.usb == true then
        for i = #pages, 1, -1 do
            if pages[i].gz_debug_reports then table.remove(pages, i) end
        end
    end

    -- Grimmory build: no "Home Folder" question. The home folder is the
    -- Grimmory folder the plugin creates (downloads land there).
    pcall(function()
        local g = grimmoryPlugin(ctx)
        if g and type(g.useLibraryAsHome) == "function" then g:useLibraryAsHome() end
    end)

    local ok_gp, grimmory_page, connect_page, recent_page = pcall(buildGrimmoryPage, ctx)
    if not ok_gp then grimmory_page, connect_page, recent_page = nil, nil, nil end
    -- (Home's recently read on every device: after the Library View page, both about Home)
    if recent_page then
        local at = #pages
        for i, page in ipairs(pages) do if page.title == _("Library View") then at = i + 1 end end
        table.insert(pages, at, recent_page)
    end
    -- GZreader: what Home has: the daily paper and the game board (ticked the first time
    -- the guide asks; gzreader_gameboard.lua), and Home as a widget board instead of
    -- the bookshelves; after the other pages about Home
    local okh, shelf_page = pcall(function()
        local g = grimmoryPlugin(ctx)
        local okb, Board = pcall(require, "gzreader_gameboard")
        if not (g and okb and type(g.store) == "table") then return nil end
        return {
            title       = _("On Home"),
            description = _("The daily paper: news from feeds you choose, once a day.") .. "\n"
                .. _("The game board: the paper's puzzles, and themed ones from your books, the season or a category, with achievements.") .. "\n"
                .. _("Both stand on Home's bookshelf among your books, or are cards on the widget board.") .. "\n"
                .. _("The widget board: Home as cards of your day (what you're reading, the paper, notes, the calendar and more) in place of the bookshelves.") .. "\n"
                .. _("Each can be changed later (Settings, and View in the quick panel)."),
            choice_type = "checkbox",
            gz_home_shelf = true,
            choices     = Board.setupChoices(g),
            -- (the board's tick said either way: unticked turns it off; without it, it's left as it is)
            on_apply    = function(sel)
                sel = type(sel) == "table" and sel or {}
                sel.gz_board = sel.gz_board == true
                pcall(Board.applySetup, g, sel)
            end,
        }
    end)
    if okh and shelf_page then
        local at = #pages
        for i, page in ipairs(pages) do
            if page.title == _("Library View") or page.gz_server_recent then at = i + 1 end
        end
        table.insert(pages, at, shelf_page)
    end
    if connect_page then table.insert(pages, 1, connect_page) end
    if grimmory_page then
        if type(grimmory_page.fill_sync) == "function" then
            for _i, page in ipairs(pages) do
                if page.gz_sync_page then
                    page.grimmory_title, page.grimmory_description = page.title, page.description
                    grimmory_page.sync_page = page
                end
            end
            pcall(grimmory_page.fill_sync)
        end
        -- (set up on this device: the Tabs page's ticks follow the services ticked;
        -- what was chosen, the QR code or the list of services, comes when the guide ends)
        for _i, page in ipairs(pages) do
            if page.gz_tabs_page then grimmory_page.tabs_page = page end
            if page.finale and type(grimmory_page.finish) == "function" then
                local apply = page.on_apply
                page.on_apply = function(...)
                    if apply then pcall(apply, ...) end
                    pcall(grimmory_page.finish)
                end
            end
        end
        table.insert(pages, 1, grimmory_page)
    end

    -- Inject real cover art and rendered icons into preview pages.
    local ok_inject, err_inject = pcall(function()
        local covers  = loadQuickstartCovers(3, sample_books)
        local Device  = require("device")
        local scr_w   = Device.screen:getWidth()
        local scr_h   = Device.screen:getHeight()
        local avail_w = scr_w - Device.screen:scaleBySize(80)
        -- Mirror QuickstartScreen's image slot dimensions so the canvas fills it at 1:1.
        local qs_pad  = Device.screen:scaleBySize(20)
        local img_h   = scr_h - Device.screen:scaleBySize(60) - 1 - math.floor(scr_h * 0.40)
        local slot_w  = scr_w - qs_pad * 2
        local slot_h  = img_h - Device.screen:scaleBySize(8)
        local mosaic_bb       = buildMosaicBB(covers, avail_w)
        local shelf_bb        = buildShelfBB(covers, avail_w)
        -- (the sleep screen tiles: small screens)
        local sleep_w         = Device.screen:scaleBySize(150)
        local sleep_h         = math.floor(sleep_w * scr_h / scr_w)
        for _i, page in ipairs(pages) do
            for _j, choice in ipairs(page.choices or {}) do
                if choice.preview then choice.image_bb = buildSleepBB(choice.preview, covers, sleep_w, sleep_h) end
            end
        end
        local list_bb         = buildListBB(covers, avail_w)
        local context_menu_bb = buildContextMenuBB(slot_w, slot_h, covers[1])
        local quicksettings_bb = buildQuickSettingsBB(slot_w, slot_h)
        local page_browser_bb = buildPageBrowserBB(slot_w, slot_h)
        local home_bb         = buildHomeIconBB(avail_w)
        for _i, c in ipairs(covers) do c.bb:free() end
        for _i, page in ipairs(pages) do
            if page.title == _("Context Menu") and context_menu_bb then
                page.image_bb, page.image = context_menu_bb, nil
            elseif page.title == _("Home Folder") and home_bb then
                page.image_bb, page.image = home_bb, nil
            elseif page.title == _("Quick Settings") and quicksettings_bb then
                page.image_bb, page.image = quicksettings_bb, nil
            elseif page.title == _("Page Browser") and page_browser_bb then
                page.image_bb, page.image = page_browser_bb, nil
            end
            if page.choices then
                for _j, choice in ipairs(page.choices) do
                    if choice.id == "bookshelf" and shelf_bb then
                        choice.image_bb, choice.image = shelf_bb, nil
                    elseif choice.id == "mosaic" and mosaic_bb then
                        choice.image_bb, choice.image = mosaic_bb, nil
                    elseif choice.id == "list" and list_bb then
                        choice.image_bb, choice.image = list_bb, nil
                    end
                end
            end
        end
    end)
    if not ok_inject then
        local logger = require("common/zen_logger").new("quickstart_pages")
        logger.warn("cover injection failed:", err_inject)
    end

    return pages
end

-- Once the install guide closes: saves its choices and redraws what they change.
function M.finish(plugin)
    local config = plugin.config
    if type(config._meta) ~= "table" then config._meta = {} end
    config._meta.quickstart_completed = true
    config._meta.quickstart_menu_tour_pending = true
    config._meta.quickstart_reader_tour_pending = true
    plugin:saveConfig()
    G_reader_settings:flush() -- KOReader writes its own settings only on exit or sleep
    -- Pages behind the guide (Home) kept the old tabs and clock; both wait while Settings is open.
    local settings_apply = require("modules/settings/zen_settings_apply")
    settings_apply.refresh_navbar_on_menu_close()
    settings_apply.defer_until_settings_close("quickstart_clock", function()
        require("ui/uimanager"):broadcastEvent(require("ui/event"):new("TimeFormatChanged"))
    end)
end

-- ---------------------------------------------------------------------------

M.UPDATE_PAGES = {
    -- Add per-version pages when releasing updates. Example:
    -- ["0.1.0"] = {
    --     { title = "What's New in 0.1.0", image = img("0.1.0/feature.png"), description = "..." },
    -- },
}

function M.build_update_pages(version)
    local pages = {}
    for _i, page in ipairs(M.UPDATE_PAGES[version] or {}) do
        pages[#pages + 1] = page
    end
    return pages
end

-- Bullet list shown on the post-update splash screen (ZenScreen).
local ok_cl, changelog = pcall(require, "config/changelog")
M.CHANGELOGS = ok_cl and type(changelog) == "table" and changelog or {}

return M
