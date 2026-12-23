-- Device-local UI privacy. The verifier never travels with copied preferences.
-- The keypad is painted last by UIManager, above even modal dialogs and toasts.
local _ = require("gettext")
local UI = require("ui/uimanager")
local Lock = { key = "gz_screen_lock", failures = 0 }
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

local function prompt(stage, target, after)
    Lock.prompt = { stage = stage, target = target, after = after, digits = "", focus = 1 }
    redraw(true)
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
    if Lock.config and (Lock.config.mode == "all" or Lock.visible()) then prompt("unlock") end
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
function Lock.press(key)
    local p = Lock.prompt
    if not p then return end
    if key == "back" then
        if p.stage ~= "unlock" then Lock.prompt = nil; redraw(true) end
        return
    end
    if Lock.until_time and os.time() < Lock.until_time then
        p.message = _("Try again in 30 seconds")
    elseif key == "del" then
        p.digits, p.message = p.digits:sub(1, -2), nil
    elseif key:match("^%d$") then
        p.message = nil
        p.digits = p.digits .. key
        if #p.digits == 6 then
            local ok, after = pcall(submit, p)
            if not ok then p.digits, p.message = "", _("Passcode unavailable")
            elseif after then after() end
        end
    end
    redraw()
end

local function layout(screen)
    local w, h = screen:getWidth(), screen:getHeight()
    local step = math.floor(math.min(w / 4, h / 7))
    return math.floor((w - 3 * step) / 2), math.floor(h / 2 - step), step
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
function Lock.paint(screen)
    local p = Lock.prompt
    local bb = screen.bb
    local B = require("ffi/blitbuffer")
    local Font = require("ui/font")
    local Text = require("ui/widget/textwidget")
    local x, y, step = layout(screen)
    local mid = math.floor(screen:getWidth()/2)
    local function label(str, cx, cy, size, width, inverse)
        local w = Text:new{ text = str, max_width = width, face = Font:getFace("cfont", size),
            fgcolor = inverse and B.COLOR_WHITE or B.COLOR_BLACK }
        local d = w:getSize()
        w:paintTo(bb, math.floor(cx-d.w/2), math.floor(cy-d.h/2))
        w:free()
    end
    bb:fill(B.COLOR_WHITE)
    label(titles[p.stage], mid, y-step*1.65, 24, mid*1.9)
    label(p.message or (string.rep("●  ", #p.digits)..string.rep("○  ", 6-#p.digits)), mid, y-step*0.75, 19, mid*1.9)
    for i, key in ipairs(keys) do
        if key ~= "back" or p.stage ~= "unlock" then
            local left, top = x + ((i-1)%3)*step, y + math.floor((i-1)/3)*step
            local focus = p.focus == i and not require("device"):isTouchDevice()
            local pad = math.floor(step*0.06)
            bb:paintBorder(left+pad, top+pad, step-2*pad, step-2*pad, math.max(1,math.floor(step/60)), B.COLOR_BLACK, pad)
            if focus then bb:paintRect(left+pad, top+pad, step-2*pad, step-2*pad, B.COLOR_BLACK) end
            local text = key == "del" and _("Delete") or key == "back" and _("Cancel") or key
            label(text, left+step/2, top+step/2, #key == 1 and 26 or 15, step-2*pad, focus)
        end
    end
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
