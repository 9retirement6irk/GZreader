-- GZreader: the flash settings of GZreader and ZenOS, shown in Settings → Display and light → Screen → E-ink settings after KOReader's Full refresh rate
-- (common/gz_settings.lua screenItem; until 1.28.3 they were General →
-- Screen refresh):
--   Flash on every page turn       (the Kindles' page turns; gzreader_eink)
--   Flash when the screen changes  (Kindles without REAGL only; gzreader_eink)
--   Darker text (experimental)     (Kindles, while reading; gzreader_darktext)
--   Colour refresh                 (colour Kindles: which refreshes show colour; gzcolourrefresh)
--   Partial pages refresh          (ZenOS: a library page that isn't full)
-- ZenOS's "Flash on every CBZ page turn" isn't offered: KOReader's "Always
-- flash on pages with images" covers comics too (reader_flash_cbz.lua).
-- Receives ctx: { plugin, config, ... } as the other sections do.

local _ = require("gettext")
local icons = require("common/inline_icon_map")
local IconItem = require("common/ui/icon_menu_item")

local M = {}

function M.build(ctx)
    local config = ctx.config
    local plugin = ctx.plugin
    local items = {}
    local ok_eink, Eink = pcall(require, "gzreader_eink")
    if not ok_eink or type(Eink) ~= "table" then Eink = nil end

    -- every page turn flashes the screen clean (on by default on the Kindles
    -- without REAGL: Kindle 2, DX, 3, 4)
    if Eink and Eink.flashPageTurns then
        items[#items + 1] = IconItem.decorate({
            text = _("Flash on every page turn"),
            help_text = _("Every page turn flashes the screen clean, as the Kindle's own reader does: no grey trace of the last pages. Off: a flash every 6 pages, quicker turns. On by default on the Kindle 2, DX, 3 and 4. Replaces a Full refresh rate chosen above (or in a book's menu)."),
            checked_func = function() return Eink.pageTurnsTicked() end,
            callback = function() Eink.setFlashPageTurns(not Eink.pageTurnsTicked()) end,
        }, icons.reader_flash_cbz)
    end

    -- Kindles without REAGL (Kindle 3 …): flash on screen changes
    if Eink and Eink.applies and Eink.applies() then
        items[#items + 1] = IconItem.decorate({
            text = _("Flash when the screen changes"),
            help_text = _("Less ghosting: switching tabs and opening or closing a menu or a book flash the screen clean. Off: quicker, but a grey trace of the last screen stays until the next flash. Page turns: Flash on every page turn, above."),
            checked_func = function() return Eink.enabled() end,
            callback = function() Eink.setEnabled(not Eink.enabled()) end,
        }, icons.refresh)
    end

    -- Kindles: darker text while reading, by a colder panel temperature (gzreader_darktext)
    local ok_dark, DarkText = pcall(require, "gzreader_darktext")
    local dark = ok_dark and type(DarkText) == "table" and type(DarkText.available) == "function"
        and DarkText.available() == true and DarkText.menuItem()
    if dark then items[#items + 1] = IconItem.decorate(dark, icons.display) end

    -- Colour Kindles: how refreshes are sent so that colour shows (frontend/device/kindle/gzcolourrefresh.lua)
    local ok_cr, ColourRefresh = pcall(require, "device/kindle/gzcolourrefresh")
    local okd, Device = pcall(require, "device")
    if ok_cr and type(ColourRefresh) == "table" and okd and type(Device) == "table" and type(Device.screen) == "table"
            and Device.screen._gz_colour_refresh == true then
        local function choice(id, text, help)
            return {
                text = text, help_text = help, radio = true,
                checked_func = function() return ColourRefresh.mode() == id end,
                callback = function()
                    G_reader_settings:saveSetting(ColourRefresh.SETTING, id)
                    require("ui/uimanager"):setDirty("all", "full")
                end,
            }
        end
        items[#items + 1] = IconItem.decorate({
            text = _("Colour refresh"),
            help_text = _("How this Kindle's screen is refreshed so that pictures, covers, wallpapers and the sleep screen show their colours."),
            sub_item_table = {
                choice("colour", _("Pictures and highlights"), _("Pages with pictures, colour highlights, covers, wallpapers and the sleep screen are refreshed for colour; pages of text keep the usual page turn.")),
                choice("detect", _("Detect colour on pages"), _("Also check page pixels for small areas of colour that might otherwise stay grey. This can slow down page turns.")),
                choice("every", _("Every page"), _("Every page is refreshed for colour, pages of text too. Try this if something that should be in colour stays grey.")),
                choice("nodither", _("Usual refreshes, colour kept"), _("The usual refreshes, without the screen's own grey dithering (which removes colour). Colours can look paler.")),
                choice("off", _("Off"), _("The usual refreshes: pictures in greys, except under menus.")),
            },
        }, icons.display)
    end

    items[#items + 1] = IconItem.decorate({
        text = _("Partial pages refresh"),
        help_text = _("Flash the screen in the library when a page is not full of books to prevent ghosting."),
        checked_func = function()
            return config.features.partial_page_repaint == true
        end,
        callback = function()
            config.features.partial_page_repaint = config.features.partial_page_repaint ~= true
            plugin:saveConfig()
        end,
    }, icons.refresh)

    return items
end

return M
