local path = arg[1]
package.path = path .. "/?.lua;" .. package.path
local function noop() end
local settings = {}
G_reader_settings = {
    readSetting = function(_, k) return settings[k] end,
    saveSetting = function(_, k, v) settings[k] = v end,
    delSetting = function(_, k) settings[k] = nil end,
    flush = noop,
}
local dirty = 0
local queued -- (a list: tasks kept to run later; nil: run at once)
local ui = { _window_stack = {}, setDirty = function() dirty = dirty + 1 end, show = noop, unschedule = noop,
    scheduleIn = function(_, _secs, fn) if queued then queued[#queued + 1] = fn else fn() end end }
package.loaded["ui/uimanager"] = ui
package.loaded["ui/widget/infomessage"] = { new = noop }
package.loaded.gettext = function(s) return s end
local S = require("gzreader_spake")
local L = require("gzreader_lock")
local function enter(code)
    for digit in code:gmatch(".") do L.press(digit) end
end
local a, b = "012345", "987654"
L.start()
assert(not L.config and not L.prompt)
local rows = L.item().sub_item_table_func()
rows[2].callback()
enter(a)
assert(not L.config and not settings[L.key] and L.prompt.digits == "")
enter(b)
assert(not L.config and L.prompt.stage == "new")
enter(a); enter(a)
local record = settings[L.key]
assert(record.mode == "all" and #record.hash == 64 and record.hash == S.passcode(a, record.salt))
for k in pairs(record) do assert(k == "mode" or k == "hash" or k == "salt") end
package.loaded.gzreader_lock = nil
L = require("gzreader_lock")
L.start()
L.press("back")
assert(L.prompt.stage == "unlock")
for i=1,5 do enter(b) end
enter(a)
assert(L.prompt and L.until_time)
L.until_time = os.time()-1
enter(a)
assert(not L.prompt)
L.sleep()
assert(L.prompt)
enter(a)
L.configure("off"); enter(b); L.press("back")
assert(L.config == record)
L.configure("notes"); enter(a); enter(b); enter(b)
assert(L.private() and L.config.salt ~= record.salt)
L.sleep()
assert(not L.prompt)
local opens = 0
local function open()
    opens = opens + 1
    ui._window_stack[1] = { widget = { _gz_private_note = true } }
end
assert(L.guard(open))
L.press("back")
assert(opens == 0 and not L.prompt)
assert(L.guard(open))
enter(b)
L.checkWindows()
assert(opens == 1 and not L.guard(open))
L.sleep()
assert(L.prompt.stage == "unlock")
enter(b)
ui._window_stack = {}
L.checkWindows()
assert(L.guard(open))
L.press("back")
L.configure("off"); enter(b)
assert(not L.prompt and not settings[L.key] and not L.guard(open))

-- each key tapped shows for a moment: its digit in the row (then a dot), the key black (then white)
L.configure("all"); enter(a); enter(a)
queued = {}
L.sleep()
L.press("4")
local p = L.prompt
assert(p.reveal == 1 and p.pressed == 4 and L.dots(p) == "4  ○  ○  ○  ○  ○", L.dots(p))
L.press("2")
assert(p.reveal == 2 and p.pressed == 2 and L.dots(p) == "●  2  ○  ○  ○  ○", L.dots(p))
for _, fn in ipairs(queued) do fn() end
queued = {}
assert(p.reveal == nil and p.pressed == nil and L.dots(p) == "●  ●  ○  ○  ○  ○", "after a moment: dots and white keys")
L.press("del"); L.press("del")
assert(p.pressed == 10 and p.reveal == nil and p.digits == "")
queued = {}
for digit in a:gmatch(".") do L.press(digit) end
assert(L.prompt == p and p.checking and p.reveal == 6 and p.pressed == 5 and L.dots(p) == "●  ●  ●  ●  ●  5",
    "the sixth shown before it's checked " .. L.dots(p))
L.press("9")
assert(p.digits == a, "keys wait while the code is checked")
for _, fn in ipairs(queued) do fn() end
queued = nil
assert(not L.prompt, "…then checked: unlocked")

-- asleep with a sleep screen up: the keypad waits under it (the sleep screen drawn over it), and is there on wake
local order = {}
local sleeping = { covers_fullscreen = true, background = "black",
    paintTo = function(_, _bb, x, y) order[#order + 1] = "sleep screen " .. x .. "," .. y end }
package.loaded["ui/screensaver"] = { screensaver_widget = sleeping }
ui._window_stack = { { widget = {}, x = 0, y = 0 }, { widget = sleeping, x = 0, y = 0 } }
dirty = 0
L.sleep()
assert(L.dormant() == 2 and L.prompt and L.prompt.stage == "unlock" and dirty == 0, "a sleep screen up: the keypad waits, nothing drawn over it")
package.loaded["ffi/blitbuffer"] = { COLOR_WHITE = "white", COLOR_BLACK = "black" }
package.loaded["ui/font"] = { getFace = function() return {} end }
package.loaded["ui/widget/textwidget"] = { new = function(_, t)
    return { getSize = function() return { w = 10, h = 10 } end, free = noop,
        paintTo = function() order[#order + 1] = "text " .. t.text end }
end }
package.loaded.device = { isTouchDevice = function() return true end }
local bb = setmetatable({}, { __index = function(_, k) return function() order[#order + 1] = k end end })
local screen = { bb = bb, getWidth = function() return 600 end, getHeight = function() return 800 end }
L.paint(screen)
assert(#order == 0, "a sleep screen on a background of its own: all of the screen is its, no keypad drawn")
sleeping.background = nil
local toast = { paintTo = function() order[#order + 1] = "toast" end }
ui._window_stack[3] = { widget = toast, x = 0, y = 0 }
L.paint(screen)
assert(order[1] == "fill" and order[#order - 1] == "sleep screen 0,0" and order[#order] == "toast",
    "a sleep screen not covering the screen: the keypad under it, so it shows around it " .. table.concat(order, " | "))
package.loaded["ui/screensaver"].screensaver_widget = nil
ui._window_stack = { ui._window_stack[1] }
assert(not L.dormant())
order = {}
L.paint(screen)
assert(order[1] == "fill" and order[#order] ~= "sleep screen 0,0" and order[#order]:match("^text"), "awake: the keypad alone")
-- A tap reuses the visible keypad. Any other paint must still hide the whole screen.
local stack = {}
local old_dirty = ui.setDirty
ui.setDirty = function(_, _, mode, region) stack[#stack + 1] = { mode = mode, region = region } end
package.loaded.device.screen = screen
package.loaded["ui/geometry"] = { new = function(_, r) return r end }
queued = {}
local function paint(keys_expected, full, widget_painted)
    order = {}
    if widget_painted then L.paint(screen) else L.paint(screen, stack) end
    stack = {}
    local borders = 0
    for _, op in ipairs(order) do if op == "paintBorder" then borders = borders + 1 end end
    assert(borders == keys_expected and (order[1] == "fill") == full, "unexpected keypad repaint: " .. borders)
end
L.press("1")
assert(#stack == 2 and stack[2].mode == "fast")
paint(1, false)
L.press("2")
assert(#stack == 3 and stack[3].mode == "ui")
paint(2, false)
L.press("2")
assert(#stack == 2, "one key refresh for a repeated digit")
paint(1, false)
L.hiding()
paint(1, false)
L.press("del")
stack[#stack+1] = { region = {} }
paint(11, true) -- a refresh from outside the keypad
L.press("del")
paint(11, true, true) -- a widget painted underneath the lock
L.press("del")
stack[1].region = {} -- merged rectangles lose their original identity
paint(11, true)
local band
package.loaded["common/ui/background"] = {
    library_path = function() return "paper" end,
    paintScreenRegion = function(_, _, dy, _, sy, w, h)
        assert(sy == dy and w == screen:getWidth())
        band = h
        return true
    end,
}
L.paint(screen)
assert(band == screen:getHeight())
L.press("3")
paint(2, false)
assert(band < screen:getHeight() / 5, "only restore wallpaper behind the dots")
package.loaded["common/ui/background"] = nil
L.press("del")
paint(11, true) -- wallpaper no longer available
L.prompt = { stage = "access", digits = "", focus = 1 }
L.press("1")
paint(12, true) -- new Notes prompt starts with a full cover, including Cancel
L.press("2")
paint(2, false)
L.press("back")
assert(not L.prompt)
ui.setDirty, queued, package.loaded.device.screen = old_dirty, nil, nil
L.sleep()
assert(L.prompt and dirty > 0, "no sleep screen (leave the screen as it is): the keypad drawn at once")
enter(a)
local um = io.open(path .. "/../../frontend/ui/uimanager.lua"):read("*a")
assert(um:find("self._gz_lock.prompt and type(event) == \"table\" and not self._gz_lock.dormant() then", 1, true)
    and um:find("if lock and lock.prompt and (dirty or self._refresh_stack[1]) then", 1, true),
    "UIManager: under a sleep screen the keypad doesn't take the keys, and is drawn (the sleep screen over it)")
L.configure("off"); enter(a)
assert(not L.prompt and not settings[L.key])
print("Lock screen checks passed")
