-- The passcode's keypad (gzreader_lock.lua): over the Home wallpaper; a key tapped turns black and its digit
-- shows in the row (then a dot); asleep, the sleep screen shows with the keypad waiting under it (the sleep screen
-- drawn over it, taps not taken), and the keypad is there on wake; a sleep message alone (no background) shows
-- the keypad around it, not Home. Shots: lock-1-keypad, lock-2-tapped, lock-3-dot, lock-4-asleep, lock-5-awake,
-- lock-6-checking, lock-7-message, lock-8-colour (a colour canvas). Checks in <out>/lock-checks.txt.
--   GZ_EMU_PICTURE=tools/gzreader/tests/media/cover.jpg GZ_EMU_MODEL=scribe GZ_EMU_TREE=<tree>/koreader ./run.sh lock_keypad.lua <out>
local s = { start = 12 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function Lock() return require("gzreader_lock") end
local function grey(E, x, y) return E.display:getPixel(x, y):getColor8().a end
add({ fn = function()
    local UIManager = require("ui/uimanager")
    for _i, w in ipairs(UIManager._window_stack or {}) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIManager:close(w.widget) end
    end
end, after = 4 })
add({ fn = function(E)
    -- a Home wallpaper, and a sleep screen of a picture from the screensavers folder
    local pic = os.getenv("GZ_EMU_PICTURE") or ""
    os.execute("mkdir -p /mnt/us/GZreader/wallpapers /mnt/us/screensavers && cp '" .. pic .. "' /mnt/us/GZreader/wallpapers/wall.jpg && cp '"
        .. pic .. "' /mnt/us/screensavers/a.jpg")
    require("common/gz_immich_wallpaper").setPicture("/mnt/us/GZreader/wallpapers/wall.jpg")
    G_reader_settings:saveSetting("gzreader_sleep_auto", false)
    G_reader_settings:saveSetting("screensaver_type", "random_image")
    G_reader_settings:saveSetting("screensaver_dir", "/mnt/us/screensavers")
    E.say("wallpaper", tostring(require("common/ui/background").library_path()))
end, after = 6 })
add({ fn = function(E)
    -- a passcode for all of GZreader (123456), asked for now as at wake
    local S = require("gzreader_spake")
    local salt = S.hex(S.random(16))
    G_reader_settings:saveSetting("gz_screen_lock", { mode = "all", salt = salt, hash = S.passcode("123456", salt) })
    local L = Lock()
    L.start()
    L.config = G_reader_settings:readSetting(L.key)
    L.sleep()
    check(E, L.prompt and L.prompt.stage == "unlock" and not L.dormant(), "the keypad asks for the passcode")
end, after = 8 })
add({ shot = "lock-1-keypad" })
add({ fn = function(E)
    local Screen = require("device").screen
    -- the corner of the screen is the wallpaper's (not plain white), as Home shows it
    check(E, grey(E, 6, 6) < 250 or grey(E, Screen:getWidth() - 6, Screen:getHeight() - 6) < 250, "…over the Home wallpaper (a corner isn't white): "
        .. grey(E, 6, 6) .. ", " .. grey(E, Screen:getWidth() - 6, Screen:getHeight() - 6))
    -- a tap on 4
    local w, h = Screen:getWidth(), Screen:getHeight()
    local step = math.floor(math.min(w / 4, h / 7))
    local x, y = math.floor((w - 3 * step) / 2), math.floor(h / 2 - step)
    E.tap({ x + math.floor(step / 2), y + step + math.floor(step / 2) })
end, after = 0.5 })
add({ fn = function(E)
    local L, Screen = Lock(), require("device").screen
    local w, h = Screen:getWidth(), Screen:getHeight()
    local step = math.floor(math.min(w / 4, h / 7))
    local x, y = math.floor((w - 3 * step) / 2), math.floor(h / 2 - step)
    check(E, L.prompt and L.prompt.digits == "4" and L.dots(L.prompt) == "4  ○  ○  ○  ○  ○",
        "a tap on 4: its digit in the row (" .. (L.prompt and L.dots(L.prompt) or "?") .. ")")
    check(E, grey(E, x + math.floor(step * 0.2), y + step + math.floor(step * 0.2)) < 60, "…and its key black on the screen: "
        .. grey(E, x + math.floor(step * 0.2), y + step + math.floor(step * 0.2)))
end, after = 0 })
add({ shot = "lock-2-tapped" })
add({ fn = function() end, after = 2.5 })
add({ shot = "lock-3-dot" })
add({ fn = function(E)
    local L, Screen = Lock(), require("device").screen
    local w, h = Screen:getWidth(), Screen:getHeight()
    local step = math.floor(math.min(w / 4, h / 7))
    local x, y = math.floor((w - 3 * step) / 2), math.floor(h / 2 - step)
    check(E, L.dots(L.prompt) == "●  ○  ○  ○  ○  ○" and grey(E, x + math.floor(step * 0.2), y + step + math.floor(step * 0.2)) > 200,
        "a moment later: a dot, and the key white again")
    -- asleep: the sleep screen shows, the keypad waits under it
    local Screensaver = require("ui/screensaver")
    Screensaver:setup()
    Screensaver:show()
    require("ui/uimanager"):broadcastEvent(require("ui/event"):new("Suspend"))
    check(E, L.dormant() and L.prompt and L.prompt.digits == "", "asleep: the keypad waits under the sleep screen, what was typed forgotten")
end, after = 8 })
add({ shot = "lock-4-asleep" })
add({ fn = function(E)
    local Screen = require("device").screen
    local w, h = Screen:getWidth(), Screen:getHeight()
    local step = math.floor(math.min(w / 4, h / 7))
    local x, y = math.floor((w - 3 * step) / 2), math.floor(h / 2 - step)
    -- the sleep picture is what's shown: no keypad (a key's border would be black at its edge)
    local edge = grey(E, x + math.floor(step * 0.06), y + step * 2 + math.floor(step / 2))
    check(E, edge > 60, "…the sleep picture shown, not the keypad (a key's edge reads " .. edge .. ")")
    E.tap({ x + math.floor(step / 2), y + math.floor(step / 2) })
end, after = 2 })
add({ fn = function(E)
    local L = Lock()
    check(E, L.prompt and L.prompt.digits == "", "…a tap then isn't a digit of the passcode")
    require("ui/screensaver"):close()
    require("ui/uimanager"):broadcastEvent(require("ui/event"):new("Resume"))
end, after = 8 })
add({ shot = "lock-5-awake" })
add({ fn = function(E)
    local L = Lock()
    check(E, L.prompt and not L.dormant() and L.prompt.stage == "unlock", "awake: the keypad, asking for the passcode")
    for d in ("123456"):gmatch(".") do L.press(d) end
    local q = L.prompt
    E.say("after six:", tostring(q and q.digits), tostring(q and q.checking), tostring(q and q.message), tostring(q and q.stage), tostring(L.until_time), q and L.dots(q) or "-")
    check(E, L.prompt and L.prompt.checking and L.dots(L.prompt) == "●  ●  ●  ●  ●  6", "the sixth digit shows while the code is checked")
end, after = 0.3 })
add({ shot = "lock-6-checking" })
add({ fn = function() end, after = 20 })
add({ fn = function(E)
    check(E, Lock().prompt == nil, "the passcode typed: unlocked")
    -- asleep with a sleep screen of a message alone, on no background (what was on the screen shows around it)
    G_reader_settings:saveSetting("screensaver_type", "disable")
    G_reader_settings:saveSetting("screensaver_show_message", true)
    G_reader_settings:saveSetting("screensaver_msg_background", "none")
    local Screensaver = require("ui/screensaver")
    Screensaver:setup()
    Screensaver:show()
    require("ui/uimanager"):broadcastEvent(require("ui/event"):new("Suspend"))
end, after = 8 })
add({ shot = "lock-7-message" })
add({ fn = function(E)
    local L, Screen, UIManager = Lock(), require("device").screen, require("ui/uimanager")
    local w, h = Screen:getWidth(), Screen:getHeight()
    local step = math.floor(math.min(w / 4, h / 7))
    local x, y = math.floor((w - 3 * step) / 2), math.floor(h / 2 - step)
    local at = L.dormant()
    local over = at and UIManager._window_stack[at].widget
    local edge = grey(E, x + math.floor(step * 0.06), y + step * 3 + math.floor(step / 2))
    check(E, over and not over.covers_fullscreen and edge < 60,
        "a sleep message alone: the keypad around it, not Home (a key's edge reads " .. edge .. ")")
    require("ui/screensaver"):close()
    UIManager:broadcastEvent(require("ui/event"):new("Resume"))
end, after = 6 })
add({ fn = function(E)
    local L = Lock()
    check(E, L.prompt and not L.dormant() and L.prompt.stage == "unlock", "…and on wake the keypad")
end, after = 2 })
add({ fn = function(E)
    -- in colour, as a Colorsoft draws it: the keypad (a key just tapped) over the wallpaper on a colour canvas
    local Screen, Device = require("device").screen, require("device")
    Screen.isColorEnabled = function() return true end
    Screen.isColorScreen = function() return true end
    Device.hasColorScreen = function() return true end
    require("gzreader_colour").enabled = function() return true end
    pcall(function() require("ffi/pic").color = true end)
    local Blitbuffer = require("ffi/blitbuffer")
    local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
    local L = Lock()
    L.prompt.digits, L.prompt.reveal, L.prompt.pressed = "12", 2, 2
    local ok, err = pcall(L.paint, { bb = bb, getWidth = function() return Screen:getWidth() end,
        getHeight = function() return Screen:getHeight() end })
    check(E, ok, "in colour: the keypad drawn on a colour canvas" .. (ok and "" or (": " .. tostring(err))))
    if ok then bb:writePNG(E.out .. "/lock-8-colour.png") end
    bb:free()
    L.prompt.digits, L.prompt.reveal, L.prompt.pressed = "", nil, nil
    local f = io.open(E.out .. "/lock-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
end, after = 2 })
return s
