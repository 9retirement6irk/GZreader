-- GZreader: the "Cards" menu style, one choice for Settings' pages, the quick
-- panel and Home's board (Settings → Display and light → Menu style):
--   "classic"  rows edge to edge with a line between them (the default)
--   "cards"    rows inside a rounded card, each with what it's set to (or
--              what's inside it) in small type under its name
-- G_reader_settings "gzreader_menu_style". This file: the setting, the card's
-- measures and its outline, and a row's second line. Who draws with it:
-- common/ui/icon_menu_item.lua (a Settings row), modules/settings/
-- zen_settings_page.lua (the card around a page's rows).
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")

local Screen = Device.screen

local M = {
    SETTING = "gzreader_menu_style",
    STYLES = { "classic", "cards" },
    ROW_SCALE = 1.12,   -- a card's row is this much taller (two lines of text)
    SUMMARY_ROWS = 4,   -- names of the rows inside, in a row's second line
}

local function S(px) return Screen:scaleBySize(px) end

function M.get()
    local gs = rawget(_G, "G_reader_settings")
    return gs ~= nil and gs:readSetting(M.SETTING) == "cards" and "cards" or "classic"
end

function M.enabled() return M.get() == "cards" end

function M.set(style)
    local gs = rawget(_G, "G_reader_settings")
    if not gs then return end
    if style == "cards" then gs:saveSetting(M.SETTING, "cards") else gs:delSetting(M.SETTING) end
end

--- The card's measures: how far in from the screen's edge, its corners, its line.
function M.inset() return S(12) end
function M.radius() return S(9) end
function M.border() return math.max(1, S(1)) end
--- Space between the card's line and what's in it.
function M.pad() return S(6) end

--- A card's outline.
function M.paint(bb, x, y, w, h, color)
    if w <= 0 or h <= 0 then return end
    bb:paintBorder(x, y, w, h, M.border(), color or Blitbuffer.COLOR_BLACK, M.radius())
end

local function textOf(item)
    local t = rawget(item, "text")
    if t == nil and type(rawget(item, "text_func")) == "function" then
        local ok, v = pcall(item.text_func)
        t = ok and v or nil
    end
    return type(t) == "string" and t ~= "" and t or nil
end

--- A row's second line: what it's set to, or the names of the rows inside it
--- (only when they're already there: a page that's built when it opens isn't
--- built to be named). nil: the row has one line.
function M.summary(item)
    if type(item) ~= "table" then return nil end
    local value = type(item.mandatory_func) == "function" and item.mandatory_func() or item.mandatory
    if value ~= nil and tostring(value) ~= "" then return tostring(value) end
    local sub = rawget(item, "sub_item_table")
    if type(sub) ~= "table" then return nil end
    local names, more = {}, false
    for _i, child in ipairs(sub) do
        local name = type(child) == "table" and textOf(child)
        if name then
            if #names >= M.SUMMARY_ROWS then more = true; break end
            names[#names + 1] = (name:gsub("%s*\u{25B8}$", "")) -- (a row that opens a page elsewhere ends in ▸)
        end
    end
    if #names == 0 then return nil end
    return table.concat(names, ", ") .. (more and "…" or "")
end

--- Settings → Display and light → Menu style.
function M.settingsItem()
    local _ = require("gettext")
    local function row(style, text)
        return {
            text = text, radio = true,
            checked_func = function() return M.get() == style end,
            callback = function()
                M.set(style)
                -- (the page that's open is drawn again in the new style)
                local page = rawget(_G, "__ZEN_UI_SETTINGS_PAGE")
                if type(page) == "table" and not page._closed then
                    pcall(function()
                        page:_recalculateDimen()
                        page:updateItems()
                    end)
                end
            end,
        }
    end
    return {
        text = _("Menu style"),
        mandatory_func = function() return M.enabled() and _("Cards") or _("Classic") end,
        help_text = _("How Settings' pages are drawn. Classic: rows from edge to edge with a line between them. Cards: rows inside a rounded card, each with what it's set to in small type under its name."),
        sub_item_table = { row("classic", _("Classic")), row("cards", _("Cards")) },
    }
end

return M
