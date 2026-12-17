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
local ui = { _window_stack = {}, setDirty = noop, show = noop }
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
print("Lock screen checks passed")
