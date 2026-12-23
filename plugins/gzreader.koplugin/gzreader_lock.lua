-- Device-local UI privacy. The verifier never travels with copied preferences.
-- The keypad is painted last by UIManager, above even modal dialogs and toasts,
-- over the Home wallpaper when there is one. While a sleep screen is up (the
-- Kindle asleep) it waits under it: the sleep screen is drawn over it, so the
-- sleep picture shows, and it comes up on wake. Each key tapped shows for a
-- moment: the key turns black and its digit stands in the row of dots, then
-- becomes a dot (the owner, 2026-12-19).
local _ = require("gettext")
local UI = require("ui/uimanager")
local Lock = { key = "gz_screen_lock", failures = 0,
    REVEAL = 1.5, -- seconds a digit just tapped shows in the row (and its key black) before it's a dot
}
local labels = { all = _("All of GZreader"), notes = _("Notes only"), off = _("Off") }
local function crypto()
    if not package.loaded.gzreader_spake then
        package.loaded.gzreader_spake = dofile("plugins/gzreader.koplugin/gzreader_spake.lua")
    end
    return package.loaded.gzreader_spake
end

local function redraw(full)
    UI:setDirty(full and "all" or nil, full and "full" or "ui")
end

-- `quiet`: not drawn now (a sleep screen is up: it comes up on wake)
local function prompt(stage, target, after, quiet)
    Lock.prompt = { stage = stage, target = target, after = after, digits = "", focus = 1 }
    if not quiet then redraw(true) end
end

--- While a sleep screen is up (the Kindle asleep, or awake with the sleep screen kept until a tap): its place in the
--- window stack. The keypad waits under it: the sleep screen and whatever is above it (KOReader's gesture lock, a
--- toast) are drawn over the keypad (Lock.paint) and hear input themselves (UIManager), so the sleep picture shows and
--- a tap still closes it; the keypad comes up after. Where the sleep screen doesn't cover the screen (a message alone,
--- a picture on no background) the keypad shows around it, not what was on the screen. "Leave the screen as it is"
--- has none: the keypad covers the screen while the Kindle sleeps.
function Lock.dormant()
    local Screensaver = package.loaded["ui/screensaver"]
    local widget = type(Screensaver) == "table" and Screensaver.screensaver_widget or nil
    if not widget then return nil end
    for i, window in ipairs(UI._window_stack or {}) do
        if window.widget == widget then return i end
    end
    return nil
end

function Lock.start()
    if Lock.started then return end
    Lock.started = true
    Lock.config = G_reader_settings:readSetting(Lock.key)
    UI._gz_lock = Lock
    if Lock.config and Lock.config.mode == "all" then prompt("unlock") end
end

function Lock.private()
    return Lock.config and Lock.config.mode == "notes"
end

function Lock.guard(after)
    if not Lock.private() or Lock.granted then return false end
    if not Lock.prompt then prompt("access", nil, after) end
    return true
end

function Lock.sleep()
    Lock.granted = nil
    Lock.prompt = nil -- discard even partially entered setup codes
    if Lock.config and (Lock.config.mode == "all" or Lock.visible()) then prompt("unlock", nil, nil, Lock.dormant()) end
end

function Lock.visible()
    for _, window in ipairs(UI._window_stack) do
        if window.widget._gz_private_note == true then return true end
    end
    return false
end

-- Closing the last protected window ends the Notes session. Also cover
-- windows restored directly (e.g. a drawing) without going through the tab.
function Lock.checkWindows()
    if Lock.visible() then
        if not Lock.granted and not Lock.prompt then prompt("unlock") end
    else
        Lock.granted = nil
    end
end

function Lock.configure(mode)
    if Lock.config then prompt("verify", mode)
    elseif mode ~= "off" then prompt("new", mode) end
end

local function save(config)
    if config then G_reader_settings:saveSetting(Lock.key, config)
    else G_reader_settings:delSetting(Lock.key) end
    G_reader_settings:flush()
    Lock.config, Lock.prompt, Lock.granted = config, nil, nil
    local board = package.loaded.gzreader_homeboard
    if board and board.privacyChanged then pcall(board.privacyChanged) end
    local cal = package.loaded.gzreader_calnotes
    if cal and cal.reset then cal.reset() end
    redraw(true)
    UI:show(require("ui/widget/infomessage"):new{
        text = config and _("Passcode saved.") or _("Lock screen turned off."), timeout = 2 })
end

local function submit(p)
    local pin = p.digits
    p.digits = ""
    local S = crypto()
    if p.stage == "new" then
        local salt = S.hex(S.random(16))
        p.pending = { mode = p.target, salt = salt, hash = S.passcode(pin, salt) }
        p.stage = "confirm"
        return
    end
    local record = p.pending or Lock.config
    if not S.equal(S.passcode(pin, record.salt), record.hash) then
        if p.pending then
            p.pending, p.stage, p.message = nil, "new", _("Codes differ. Try again.")
        else
            Lock.failures = Lock.failures + 1
            p.message = _("Incorrect passcode")
            if Lock.failures >= 5 then
                Lock.until_time = os.time() + 30
                p.message = _("Try again in 30 seconds")
            end
        end
        return
    end
    Lock.failures, Lock.until_time = 0, nil
    if p.stage == "confirm" then return save(p.pending) end
    if p.stage == "verify" then
        if p.target == "off" then return save(nil) end
        return prompt("new", p.target)
    end
    Lock.prompt = nil
    Lock.granted = Lock.private() or nil
    redraw(true)
    return p.after
end

local keys = { "1","2","3","4","5","6","7","8","9","del","0","back" }
local index = {}
for i, key in ipairs(keys) do index[key] = i end

local function layout(screen)
    local w, h = screen:getWidth(), screen:getHeight()
    local step = math.floor(math.min(w / 4, h / 7))
    return math.floor((w - 3 * step) / 2), math.floor(h / 2 - step), step
end

local function device_screen()
    local ok, Device = pcall(require, "device")
    return ok and type(Device) == "table" and Device.screen or nil
end

-- What a key changed, drawn again: the row of dots and the keys tapped now and before (quicker on e-ink than the
-- whole screen); the whole keypad where the screen isn't known.
local function dots_band(y, step)
    return math.floor(y - step * 1.2), math.ceil(step * 0.9)
end

local function show_press(p, before)
    local s = device_screen()
    if not s then return redraw() end
    local Geom = require("ui/geometry")
    local x, y, step = layout(s)
    local top, height = dots_band(y, step)
    local function refresh(mode, region)
        p.regions = p.regions or {}
        p.regions[region] = true
        UI:setDirty(nil, mode, region)
    end
    refresh("ui", Geom:new{ x = 0, y = top, w = s:getWidth(), h = height })
    local function key_region(i, mode)
        local pad = math.floor(step * 0.06)
        refresh(mode, Geom:new{ x = x + ((i - 1) % 3) * step + pad, y = y + math.floor((i - 1) / 3) * step + pad,
            w = step - 2 * pad, h = step - 2 * pad })
    end
    -- Fast black feedback on touch screens. Restore the old label in greyscale.
    if p.pressed then key_region(p.pressed, require("device"):isTouchDevice() and "fast" or "ui") end
    if before and before ~= p.pressed then key_region(before, "ui") end
end

-- The digit shown and the key black for Lock.REVEAL seconds, then a dot and a white key again.
local function hide_later(p)
    if Lock.hiding then UI:unschedule(Lock.hiding) end
    Lock.hiding = function()
        Lock.hiding = nil
        if Lock.prompt ~= p or p.checking then return end
        local before = p.pressed
        p.reveal, p.pressed = nil, nil
        show_press(p, before)
    end
    UI:scheduleIn(Lock.REVEAL, Lock.hiding)
end

function Lock.press(key)
    local p = Lock.prompt
    if not p or p.checking then return end
    if key == "back" then
        if p.stage ~= "unlock" then Lock.prompt = nil; redraw(true) end
        return
    end
    local before = p.pressed
    p.pressed, p.reveal = index[key], nil
    if Lock.until_time and os.time() < Lock.until_time then
        p.message = _("Try again in 30 seconds")
    elseif key == "del" then
        p.digits, p.message = p.digits:sub(1, -2), nil
    elseif key:match("^%d$") then
        p.message = nil
        p.digits = p.digits .. key
        p.reveal = #p.digits
        if #p.digits == 6 then
            -- (the sixth shown first, then checked: checking takes a moment on an older Kindle)
            p.checking = true
            show_press(p, before)
            UI:scheduleIn(0.05, function() Lock.check(p) end)
            return
        end
    end
    show_press(p, before)
    hide_later(p)
end

--- The six digits of prompt `p` checked, once the sixth was shown.
function Lock.check(p)
    if Lock.prompt ~= p or not p.checking then return end
    p.checking, p.reveal, p.pressed = nil, nil, nil
    local ok, after = pcall(submit, p)
    if not ok then p.digits, p.message = "", _("Passcode unavailable")
    elseif after then after() end
    redraw()
end

local moves = { Left = -1, Right = 1, Up = -3, Down = 3 }
function Lock.input(event, screen)
    local p = Lock.prompt
    local arg = event.args and event.args[1]
    if event.handler == "onGesture" and arg and arg.ges == "tap" and arg.pos then
        local x, y, step = layout(screen)
        local i, j = math.floor((arg.pos.x-x)/step), math.floor((arg.pos.y-y)/step)
        if i >= 0 and i < 3 and j >= 0 and j < 4 then Lock.press(keys[j*3+i+1]) end
    elseif event.handler == "onKeyPress" and arg then
        local k = arg.key
        if moves[k] then
            repeat
                p.focus = (p.focus - 1 + moves[k]) % 12 + 1
            until p.focus ~= 12 or p.stage ~= "unlock"
            redraw()
        elseif k == "Press" or k == "Enter" then Lock.press(keys[p.focus])
        elseif k == "Back" then Lock.press("back")
        elseif k == "Del" or k == "Backspace" then Lock.press("del")
        elseif type(k) == "string" then Lock.press(k) end
    end
end

local titles = { new = _("Choose a 6-digit passcode"), confirm = _("Repeat your passcode"),
    verify = _("Current passcode"), access = _("Unlock Notes"), unlock = _("Enter passcode") }
-- Reuse the opaque keypad already in the framebuffer only for our own key
-- updates. A foreign or merged refresh region, sleep screen, changed layout
-- or widget repaint must cover the entire framebuffer again.
local function keypad_only(p, screen, stack, sleep)
    local last = p.frame
    if sleep or not last or not stack or not stack[1] or not p.regions
        or last.bb ~= screen.bb or last.w ~= screen:getWidth() or last.h ~= screen:getHeight()
        or last.stage ~= p.stage or last.focus ~= p.focus then return false end
    for _, refresh in ipairs(stack) do
        if not p.regions[refresh.region] then return false end
    end
    return true
end

function Lock.paint(screen, stack)
    local p = Lock.prompt
    local bb = screen.bb
    local sleep = Lock.dormant()
    local partial = keypad_only(p, screen, stack, sleep)
    local last = p.frame
    p.frame, p.regions = nil, nil
    local over = sleep and UI._window_stack[sleep].widget
    -- (a sleep screen on a background of its own covers all of the keypad: UIManager has drawn it, nothing to add)
    if over and over.covers_fullscreen and over.background then return end
    local B = require("ffi/blitbuffer")
    local Font = require("ui/font")
    local Text = require("ui/widget/textwidget")
    local x, y, step = layout(screen)
    local sw, sh = screen:getWidth(), screen:getHeight()
    local mid = math.floor(sw/2)
    -- the Home wallpaper behind it, as Home draws it (its opacity, dark mode), when there is one
    local wall
    if partial then
        local top, height = dots_band(y, step)
        wall = last.wall
        if wall then
            partial = Lock.wallpaper(bb, sw, height, top)
        else
            bb:paintRect(0, top, sw, height, B.COLOR_WHITE)
        end
    end
    if not partial then
        wall = Lock.wallpaper(bb, sw, sh)
        if not wall then bb:fill(B.COLOR_WHITE) end
    end
    local function label(str, cx, cy, size, width, inverse, bold, plate)
        local w = Text:new{ text = str, max_width = width, face = Font:getFace("cfont", size), bold = bold,
            fgcolor = inverse and B.COLOR_WHITE or B.COLOR_BLACK }
        local d = w:getSize()
        local lx, ly = math.floor(cx-d.w/2), math.floor(cy-d.h/2)
        if plate and wall then
            -- (over a picture: on a white card of its own, to be read)
            local m = math.max(2, math.floor(step*0.1))
            bb:paintRoundedRect(lx-2*m, ly-m, d.w+4*m, d.h+2*m, B.COLOR_WHITE, 2*m)
        end
        w:paintTo(bb, lx, ly)
        w:free()
    end
    if not partial then label(titles[p.stage], mid, y-step*1.65, 24, mid*1.9, false, false, true) end
    label(p.message or Lock.dots(p), mid, y-step*0.75, 19, mid*1.9, false, true, true)
    for i, key in ipairs(keys) do
        if (not partial or i == last.pressed or i == p.pressed) and (key ~= "back" or p.stage ~= "unlock") then
            local left, top = x + ((i-1)%3)*step, y + math.floor((i-1)/3)*step
            -- (black: the key a keyboard Kindle's cursor is on, or the key just tapped)
            local dark = (p.focus == i and not require("device"):isTouchDevice()) or p.pressed == i
            local pad = math.floor(step*0.06)
            if wall or partial then bb:paintRoundedRect(left+pad, top+pad, step-2*pad, step-2*pad, B.COLOR_WHITE, pad) end
            bb:paintBorder(left+pad, top+pad, step-2*pad, step-2*pad, math.max(1,math.floor(step/60)), B.COLOR_BLACK, pad)
            if dark then bb:paintRoundedRect(left+pad, top+pad, step-2*pad, step-2*pad, B.COLOR_BLACK, pad) end
            local text = key == "del" and _("Delete") or key == "back" and _("Cancel") or key
            label(text, left+step/2, top+step/2, #key == 1 and 26 or 15, step-2*pad, dark)
        end
    end
    if not sleep then
        p.frame = { bb = bb, w = sw, h = sh, stage = p.stage, focus = p.focus, wall = wall, pressed = p.pressed }
    end
    -- a sleep screen that is up (and what is above it) drawn again over the keypad (Lock.dormant)
    if sleep then
        for i = sleep, #UI._window_stack do
            local window = UI._window_stack[i]
            window.widget:paintTo(bb, window.x or 0, window.y or 0)
        end
    end
end

--- The row under the title: a dot for each digit entered (the one just tapped as its digit, for a moment), a ring for
--- each still to come.
function Lock.dots(p)
    local marks = {}
    for i = 1, 6 do
        marks[i] = i > #p.digits and "○" or (p.reveal == i and p.digits:sub(i, i)) or "●"
    end
    return table.concat(marks, "  ")
end

--- The Home wallpaper painted over the requested horizontal band (ZenOS's: its picture, opacity and dark mode), when there is one: true.
function Lock.wallpaper(bb, w, h, top)
    local ok, Bg = pcall(require, "common/ui/background")
    if not ok or type(Bg) ~= "table" or not Bg.library_path or not Bg.paintScreenRegion then return false end
    local okp, path = pcall(Bg.library_path)
    if not okp or type(path) ~= "string" or path == "" then return false end
    local okw, painted = pcall(Bg.paintScreenRegion, bb, 0, top or 0, 0, top or 0, w, h, path)
    return okw and painted == true
end

function Lock.item()
    local function mode() return Lock.config and Lock.config.mode or "off" end
    return { text = _("Lock screen"), mandatory_func = function() return labels[mode()] end,
        help_text = _("Protect GZreader at startup and wake, or just Notes. This does not encrypt files or lock the Kindle outside GZreader."),
        sub_item_table_func = function()
            local rows = {}
            for _, id in ipairs({ "off", "all", "notes" }) do
                rows[#rows+1] = { text = labels[id], checked_func = function() return mode() == id end,
                    callback = function() if mode() ~= id then Lock.configure(id) end end }
            end
            if Lock.config then
                rows[#rows+1] = { text = _("Change passcode"), callback = function() Lock.configure(mode()) end }
            end
            return rows
        end }
end
return Lock
