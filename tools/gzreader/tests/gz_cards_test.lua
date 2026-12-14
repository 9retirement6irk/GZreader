-- The Cards menu style (common/gz_cards.lua): the setting, a row's second
-- line, the Settings row, and a page's rows never costing a row.
--   luajit gz_cards_test.lua <plugins/zenos.koplugin>
local ZEN = arg[1]
package.path = ZEN .. "/?.lua;" .. package.path
package.loaded["gettext"] = function(s) return s end
local painted = {}
package.loaded["ffi/blitbuffer"] = { COLOR_BLACK = "black" }
package.loaded["device"] = { screen = { scaleBySize = function(_s, px) return px * 2 end } }
local store = {}
_G.G_reader_settings = {
    readSetting = function(_s, k) return store[k] end,
    saveSetting = function(_s, k, v) store[k] = v end,
    delSetting = function(_s, k) store[k] = nil end,
}
local pass, fail = 0, 0
local function check(ok, what)
    if ok then pass = pass + 1; print("  ok   " .. what) else fail = fail + 1; print("  FAIL " .. what) end
end
local Cards = require("common/gz_cards")

check(Cards.get() == "classic" and Cards.enabled() == false, "Classic to begin with")
Cards.set("cards")
check(store.gzreader_menu_style == "cards" and Cards.enabled() == true, "Cards chosen: kept")
Cards.set("classic")
check(store.gzreader_menu_style == nil and Cards.get() == "classic", "Classic again: nothing kept")
store.gzreader_menu_style = "something else"
check(Cards.get() == "classic", "a value that isn't a style: Classic")
store.gzreader_menu_style = nil

-- a row's second line
check(Cards.summary({ text = "Wi-Fi", mandatory = "Auto", sub_item_table = { { text = "On" } } }) == "Auto", "a row with a value: the value")
check(Cards.summary({ text = "Font", mandatory_func = function() return 18 end }) == "18", "…also when the value is worked out")
check(Cards.summary({ text = "General", sub_item_table = { { text = "About" }, { text_func = function() return "Storage" end }, { text = "Tabs \u{25B8}" } } })
    == "About, Storage, Tabs", "a row that opens a page: the names of the rows inside (without a row's ▸)")
check(Cards.summary({ text = "Reader", sub_item_table = { { text = "A" }, { text = "B" }, { text = "C" }, { text = "D" }, { text = "E" } } }) == "A, B, C, D…",
    "at most four names, then …")
local built = false
check(Cards.summary({ text = "Books", sub_item_table_func = function() built = true; return { { text = "X" } } end }) == nil and built == false,
    "a page that's built when it opens isn't built to be named")
check(Cards.summary({ text = "Blur", checked_func = function() return true end }) == nil and Cards.summary({ text = "Empty", sub_item_table = {} }) == nil
    and Cards.summary(nil) == nil and Cards.summary({ text = "V", mandatory = "" }) == nil, "a switch, an empty page, an empty value: one line")

-- the card
local bb = { paintBorder = function(_s, x, y, w, h, bw, color, r) painted[#painted + 1] = table.concat({ x, y, w, h, bw, tostring(color), r }, ",") end }
Cards.paint(bb, 10, 20, 300, 400)
Cards.paint(bb, 10, 20, 0, 400)
check(#painted == 1 and painted[1] == "10,20,300,400,2,black,18" and Cards.inset() == 24, "the card's outline: rounded, in the screen's own measure (nothing for an empty one)")

-- Settings → Display and light → Menu style
local item = Cards.settingsItem()
local redrawn = 0
_G.__ZEN_UI_SETTINGS_PAGE = { _recalculateDimen = function() redrawn = redrawn + 1 end, updateItems = function() redrawn = redrawn + 10 end }
check(item.text == "Menu style" and item.mandatory_func() == "Classic" and #item.sub_item_table == 2 and item.sub_item_table[1].text == "Classic"
    and item.sub_item_table[1].radio == true and item.sub_item_table[1].checked_func() == true and item.sub_item_table[2].checked_func() == false,
    "Menu style: Classic or Cards, the one in use marked")
item.sub_item_table[2].callback()
check(Cards.enabled() and item.mandatory_func() == "Cards" and item.sub_item_table[2].checked_func() == true and redrawn == 11, "Cards chosen: the open page is drawn again in it")
_G.__ZEN_UI_SETTINGS_PAGE = { _closed = true, updateItems = function() error("closed") end }
item.sub_item_table[1].callback()
check(Cards.enabled() == false, "Classic chosen (no page open: nothing to draw)")
_G.__ZEN_UI_SETTINGS_PAGE = nil

-- it's in Settings → Display and light, and a Cards page shows as many rows as a Classic one
local tree = io.open(ZEN .. "/common/gz_settings_tree.lua"):read("*a")
check(tree:find('require("common/gz_cards").settingsItem()', 1, true) ~= nil, "Settings → Display and light has it")
local page = io.open(ZEN .. "/modules/settings/zen_settings_page.lua"):read("*a")
check(page:find("math.floor(self.available_height / rows)", 1, true) ~= nil and page:find("function ZenSettingsPage:paintTo", 1, true) ~= nil,
    "a Cards page: the card around its rows, as many rows as Classic")

print(pass .. " passed, " .. fail .. " failed")
os.exit(fail == 0 and 0 or 1)
