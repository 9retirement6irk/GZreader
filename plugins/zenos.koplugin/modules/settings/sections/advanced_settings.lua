-- settings/sections/advanced.lua
-- Advanced / developer settings items for ZenOS.
-- Receives ctx: { plugin, config, save_and_apply, settings_apply }

local _ = require("gettext")

local M = {}

function M.build(ctx)
    local items = {}
    local config, plugin = ctx.config, ctx.plugin
    local UIManager = require("ui/uimanager")

    -- GZreader: no Extract metadata (CoverBrowser reads a book's details and
    -- cover by itself when it shows the book; GZreader's Catalog has its own)
    -- and no Show hidden files (config/manager.lua turns a saved tick off once):
    -- the owner's call, 2026-11-11.

    -- GZreader: Partial pages refresh and GZreader's Flash when the screen
    -- changes (gzreader_eink, the Kindles without REAGL) are in General →
    -- Screen → E-ink settings (sections/gz_screen_refresh.lua).

    -- GZreader: no Allow dragging reader modals (ZenOS keeps KOReader's pop-up
    -- windows where they open; config/manager.lua turns a saved tick off once).
    -- At the end of this menu GZreader adds KOReader settings (zen_settings.lua,
    -- gz_settings.koreaderMenuItem); this menu itself is About → Advanced.

    -- GZreader: no Debug logging (KOReader's verbose log; GZreader's own
    -- diagnostic log is at the top of this menu), no Clear all gestures (the
    -- gestures plugin isn't in GZreader, nothing reads gestures.lua), no
    -- Plugin management or Patch management (turning off gzreader, zenos or
    -- coverbrowser breaks GZreader; patches are untested code).

    table.insert(items, {
        text = _("Hide connection alerts"),
        help_text = _("Hide the notices shown when Wi-Fi turns on, connects or turns off, and when a Bluetooth keyboard or remote connects or disconnects. Connection problems are still shown."),
        checked_func = function()
            return type(config.developer) == "table"
                and config.developer.hide_connection_alerts == true
        end,
        callback = function()
            if type(config.developer) ~= "table" then config.developer = {} end
            config.developer.hide_connection_alerts = config.developer.hide_connection_alerts ~= true
            plugin:saveConfig()
        end,
    })

    -- Kindle only: undoes the root filesystem changes of the Bluetooth switcher's HID setup
    -- (GZreader: kept, as it's the only way back once a remote or controller was set up;
    -- shown only while those changes are there)
    local Hid = require("modules/menu/bluetooth_adapters/kindle_hid")
    if Hid.isSupported() and Hid.isApplied() then
        table.insert(items, {
            text = _("Disable Bluetooth HID passthrough"),
            help_text = _("Undo the changes to this Kindle's system files that let Bluetooth remotes and controllers work."),
            enabled_func = Hid.isApplied,
            callback = function()
                UIManager:show(require("ui/widget/confirmbox"):new{
                    text = _("Undo the changes to this Kindle's system files for remotes and controllers? The Kindle restarts to finish."),
                    ok_text = _("Undo and restart"),
                    ok_callback = function()
                        if Hid.teardown() then return Hid.reboot() end
                        UIManager:show(require("ui/widget/infomessage"):new{
                            text = _("Could not undo all system file changes."),
                        })
                    end,
                })
            end,
            keep_menu_open = true,
        })
    end


    return items
end

return M
