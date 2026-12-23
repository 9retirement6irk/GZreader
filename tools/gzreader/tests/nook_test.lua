-- Nook 1st Edition: the e-ink controller commands GZreader sends
-- (device/nook/display_hw.lua, checked against B&N's kernel:
-- drivers/video/epson-13521) and the colour screen's touch handling
-- (device/nook/lcd.lua).
--   luajit nook_test.lua <koreader repo> <koreader base (ffi/)>
local REPO, KOROOT = arg[1], arg[2]
package.path = REPO .. "/frontend/?.lua;" .. KOROOT .. "/?.lua;" .. KOROOT .. "/frontend/?.lua;" .. package.path
local ffi = require("ffi")

local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end
local function preload(name, val) package.preload[name] = function() return val end end
preload("libs/libkoreader-lfs", { attributes = function() end, currentdir = function() return "." end })
preload("logger", { dbg = function() end, info = function() end, warn = function(...) print("    [warn]", ...) end, err = print })
local scheduled = {}
preload("ui/uimanager", {
    scheduleIn = function(_, s, f) scheduled[f] = s end,
    unschedule = function(_, f) scheduled[f] = nil end,
    nextTick = function(_, f) scheduled[f] = 0 end,
})

------------------------------------------------------------------ display_hw
print("e-ink controller commands")
local HW = require("device/nook/display_hw")
local calls, sysfs = {}, {}
local mem = ffi.new("uint8_t[?]", 600 * 944 * 2 * 2)
local lcdmem = ffi.new("uint8_t[?]", 240 * 960 * 2)
for i = 0, 600 * 944 * 2 * 2 - 1, 2 do mem[i] = 0x34; mem[i + 1] = 0x12 end -- (Android's picture)
HW.sys = {
    open = function(path)
        return ({ ["/dev/graphics/fb0"] = 10, ["/dev/graphics/fb1"] = 12, ["/dev/graphics/fb2"] = 11 })[path] or -1
    end,
    close = function() return 0 end,
    ioctl = function(fd, req, arg)
        req = tonumber(req)
        if req == 0x4602 then -- FBIOGET_FSCREENINFO
            local id = fd == 10 and "bravo-vfb" or (fd == 12 and "s3cfb" or "S1D13521")
            ffi.copy(arg.id, id)
            arg.line_length = fd == 10 and 1200 or (fd == 12 and 480 or 600)
            arg.smem_len = fd == 10 and 600 * 944 * 2 * 2 or (fd == 12 and 240 * 960 * 2 or 600 * 800 * 3)
            return 0
        elseif req == 0x4600 then -- FBIOGET_VSCREENINFO
            arg.yoffset = 944 -- (Android last showed its second buffer)
            return 0
        end
        local rec = { fd = fd, req = req }
        if req == 0x4611 then rec.blank = tonumber(arg) end
        if req == 0x4547 then
            local hwc = ffi.cast("struct gz_s1d_hwc *", arg)
            rec.len = tonumber(hwc.value)
            rec.buf = tonumber(ffi.cast("intptr_t", hwc.buffer))
        elseif req == 0x4606 then
            rec.yoffset = tonumber(ffi.cast("struct fb_var_screeninfo *", arg).yoffset)
        elseif arg ~= nil and req >= 0x4500 and req < 0x4600 then
            local p = ffi.cast("struct gz_s1d_params *", arg)
            rec.p = { p.param[0], p.param[1], p.param[2], p.param[3], p.param[4] }
        end
        calls[#calls + 1] = rec
        return 0
    end,
    mmap = function(_a, _s, _p, _f, fd) return fd == 12 and lcdmem or mem end,
    munmap = function() return 0 end,
    write = function(path, v) sysfs[#sysfs + 1] = path .. "=" .. tostring(v); return true end,
    writeOnce = function(path, v) sysfs[#sysfs + 1] = path .. "=" .. tostring(v) .. "!"; return true end,
    -- (as Android leaves them asleep: tube off, backlight off and dimmed, taps only)
    read = function(path)
        if path:match("enable$") then return "1" end
        return ({ lcd_power = "0", backlight_power = "0", backlight_level = "8", gesture_mask = "1", home_height = "1500" })[path:match("[^/]+$")]
    end,
    find = function(dir, name)
        return (dir:match("spi") and "/sys/bus/spi/devices/spi0.0/" or "/sys/bus/i2c/devices/0-0020/") .. name
    end,
}
-- by default Android's way (the direct way froze a real Nook at its first refresh)
assert(HW:open())
local woke = table.concat(sysfs, " ")
check(HW.vfb_fd == 10 and HW.epd_fd == 11 and not HW.direct and not woke:find("enable=", 1, true),
    "by default: the kernel's e-ink updates (Android's way), left on")
check(HW.partial, "…refreshing the areas that changed without a flash (by panning the vfb)")
do
    local keep_open = { HW.vfb_fd, HW.epd_fd, HW.lcdfb_fd }
    HW.vfb_fd, HW.epd_fd, HW.lcdfb_fd = nil, nil, nil
    local orig = HW.epdMode
    HW.epdMode = function() return "flash" end -- (GZ_NOOK_EPD=flash: /data/gzreader/eink-flash)
    assert(HW:open())
    HW.epdMode = orig
    check(not HW.direct and not HW.partial, "GZ_NOOK_EPD=flash: every refresh a full redraw, as before")
    HW.partial = true
    HW.vfb_fd, HW.epd_fd, HW.lcdfb_fd = keep_open[1], keep_open[2], keep_open[3]
    sysfs = {}
end
check(woke:find("0-0020/gesture_mask=16!", 1, true) and woke:find("spi0.0/lcd_power=1!", 1, true)
    and woke:find("backlight_level=64", 1, true) and woke:find("backlight_power=1", 1, true),
    "the colour screen woken: LCD powered up, backlight on at Android's level, the panel reporting finger motion (one write each)")
check(woke:find("0-0020/home_height=0!", 1, true), "…and no kernel Home strip on the panel (its touches are GZreader's)")
local unblanked = false
for _i, c in ipairs(calls) do if c.req == 0x4611 and c.fd == 12 and c.blank == 0 then unblanked = true end end
check(unblanked, "…and the LCD controller unblanked (s3cfb: FBIOBLANK, as Android does)")
HW.vfb_fd, HW.epd_fd = nil, nil
calls, sysfs = {}, {}
local orig_mode = HW.epdMode
HW.epdMode = function() return "direct" end -- (GZ_NOOK_EPD=direct)
assert(HW:open())
HW.epdMode = orig_mode
check(HW.vfb_fd == 10 and HW.epd_fd == 11 and HW.direct, "GZ_NOOK_EPD=direct: finds bravo-vfb and the S1D13521 by name, drives the e-ink directly")
check(calls[1] and calls[1].req == 0x4606 and calls[1].yoffset == 0, "shows the vfb's first buffer (Android was on its second)")
check(sysfs[1] == "/sys/devices/platform/s1d13521fb.0/enable=0", "the kernel's own e-ink updates off")

local BB = require("ffi/blitbuffer")
local page = BB.new(600, 800, BB.TYPE_BB8)
page:fill(BB.COLOR_WHITE)
calls = {}
HW:eink(page, 101, 50, 199, 20, "gu", false)
local reqs = {}
for _i, c in ipairs(calls) do reqs[#reqs + 1] = string.format("%x", c.req) end
check(table.concat(reqs, " ") == "4528 4529 4522 4511 4547 4523 4536 4528",
    "an update: wait trigger, wait frames, load area, data register, burst, end, update area, wait (" .. table.concat(reqs, " ") .. ")")
local ld = calls[3].p
check(ld[1] == 0x30 and ld[2] == 0 and ld[3] == 50 and ld[4] == 600 and ld[5] == 20, "load area: 8-bit pixels (3 << 4), whole rows 50-69")
check(calls[4].p[1] == 0x154, "pixel data goes to register 0x154 (the ioctl sends just that parameter)")
local base = tonumber(ffi.cast("intptr_t", page.data))
check(calls[5].len == 600 * 20 and calls[5].buf == base + 50 * 600, "burst: the 20 rows straight from the page buffer")
local up = calls[7].p
check(up[1] == 0x200 and up[2] == 100 and up[3] == 50 and up[4] == 200 and up[5] == 20,
    "partial update, GU waveform (2 << 8), x and width made even: 100, 50, 200 × 20")
calls = {}
HW:eink(page, 0, 0, 600, 800, "gc", true)
check(calls[7].req == 0x4534 and calls[7].p[1] == 0x300, "full refresh: UPD_FULL_AREA with GC (3 << 8)")
calls = {}
HW:eink(page, 10, 10, 30, 30, "du", false)
check(calls[7].req == 0x4536 and calls[7].p[1] == 0x100, "fast refresh: DU (1 << 8)")

print("colour screen picture")
local lcd_bb = BB.new(480, 144, BB.TYPE_BBRGB16)
lcd_bb:paintRectRGB32(0, 0, 480, 144, BB.ColorRGB32(0xFF, 0, 0, 0xFF))
calls = {}
local orig_lcd_mode = HW.lcdMode
HW.lcdMode = function() return "vfb" end
HW:lcd(lcd_bb)
local row800 = ffi.cast("uint16_t *", mem + 800 * 1200)
check(row800[0] == 0xF800 and row800[479] == 0xF800, "LCD rows go to vfb rows 800-943, RGB565 (red = 0xF800)")
check(row800[480] == 0x1234, "columns 480-599 untouched")
check(calls[1].req == 0x4642 and calls[1].fd == 10, "then the vfb's update ioctl (0x4642: copies them to the LCD)")
-- a kernel without the 2D engine (/dev/s3c-g2d): the picture written into
-- the colour screen's own framebuffer, turned 90°
HW.lcdMode = function() return "direct" end
HW.lcd_direct = nil
lcd_bb:paintRectRGB32(0, 0, 1, 1, BB.ColorRGB32(0, 0, 0xFF, 0xFF)) -- (a blue top-left pixel)
HW:lcd(lcd_bb)
local fb = ffi.cast("uint16_t *", lcdmem)
check(HW.lcd_direct and fb[0 * 240 + 239] == 0x001F and fb[0 * 240 + 238] == 0xF800 and fb[479 * 240 + 96] == 0xF800
    and fb[0 * 240 + 95] == 0, "no 2D engine: written into the s3cfb framebuffer, turned 90° into columns 96-239 (top-left lands top-right)")
HW.lcdMode = orig_lcd_mode
HW.lcd_direct = false

print("Android's way (GZ_NOOK_EPD=kernel)")
HW.direct = false
page:paintRect(0, 100, 600, 1, BB.Color8(0x80))
sysfs = {}
HW:eink(page, 0, 100, 600, 1, "gu", false)
check(ffi.cast("uint16_t *", mem + 100 * 1200)[5] == 0x8410, "grey 0x80 written to the vfb as RGB565 0x8410")
check(sysfs[1] == "/sys/devices/platform/s1d13521fb.0/redraw=1", "then the kernel redraws the page")
calls, sysfs = {}, {}
HW.vinfo.yoffset = 944
HW:einkPan()
check(#calls == 1 and calls[1].req == 0x4606 and calls[1].fd == HW.vfb_fd and calls[1].yoffset == 0 and #sysfs == 0,
    "without a flash: the vfb panned to its first buffer (the kernel refreshes what changed), no redraw")
HW.direct = true

print("giving the screens back")
sysfs, calls = {}, {}
HW:close()
check(row800[0] == 0x1234, "Android's LCD picture restored")
local joined = table.concat(sysfs, " ")
check(joined:find("enable=1", 1, true) and joined:find("redraw=1", 1, true), "kernel updates back on, Android's page redrawn")
check(joined:find("home_height=1500!", 1, true) and joined:find("gesture_mask=1!", 1, true) and joined:find("lcd_power=0!", 1, true) and joined:find("backlight_power=0", 1, true)
    and joined:find("backlight_level=8", 1, true), "the colour screen and touch panel left as Android had them (it wakes them itself)")

------------------------------------------------------------------ fewer refreshes
print("e-ink refreshes through the kernel: as few as possible")
do
    local redraws, staged = 0, {}
    local fakeHW = { EINK_W = 600, EINK_H = 800, direct = false }
    function fakeHW:open() return self end
    function fakeHW:einkStage(_bb, y, h) staged[#staged + 1] = y .. "+" .. h end
    function fakeHW:einkRedraw() redraws = redraws + 1 end
    function fakeHW:close() end
    local real_hw = package.loaded["device/nook/display_hw"]
    package.loaded["device/nook/display_hw"] = fakeHW
    package.loaded["device/nook/framebuffer"] = nil
    local FB = require("device/nook/framebuffer")
    local fb = FB:new{ device = { getDeviceScreenDPI = function() return 167 end }, debug = function() end }
    package.loaded["device/nook/display_hw"] = real_hw
    local time = require("ui/time")
    local now, timer = 0, nil -- (ms; the one pending timer: { at, fn })
    fb.now = function() return time.ms(now) end
    local screen_under = { covers_fullscreen = true } -- (Home or the book)
    local top = screen_under
    fb.topWidget = function() return top end
    fb.schedule = function(this, ms, fn)
        this.scheduled = fn
        timer = fn and { at = now + ms, fn = fn } or nil
    end
    local function advance(ms)
        local target = now + ms
        while timer and timer.at <= target do
            now = timer.at
            local t = timer
            timer = nil
            t.fn()
        end
        now = target
    end
    -- a tap, its highlight, the menu it opens and the status bar: one refresh
    advance(10000)
    fb:noteInput()
    fb:refreshFast(100, 700, 80, 40)
    advance(60)
    fb:refreshUI(0, 0, 600, 500)
    advance(40)
    fb:refreshUI(0, 760, 600, 40)
    check(redraws == 0 and #staged == 3, "nothing refreshed while the updates are coming (each copied into the page at once)")
    advance(149)
    check(redraws == 0, "…not before they've stopped for 150 ms")
    advance(1)
    check(redraws == 1, "a tap, its highlight, the menu it opens and the status bar under it: one refresh, not three")
    advance(5000)
    check(redraws == 1, "and no more after")
    -- updates that keep coming (a page drawn in pieces): at most 600 ms after the first
    fb:noteInput()
    for _i = 1, 10 do fb:refreshUI(0, 0, 600, 100); advance(100) end
    check(redraws == 2, "updates that keep coming: refreshed 600 ms after the first one asked (" .. redraws .. ")")
    advance(5000)
    check(redraws == 3, "…and once more for the ones after that")
    -- the clock while you read (no tap for minutes): no refresh of its own
    advance(60000)
    fb:refreshUI(500, 0, 100, 30)
    advance(60000)
    fb:refreshUI(500, 0, 100, 30)
    advance(60000)
    check(redraws == 3, "the clock changing while you read: no refresh of its own")
    fb:noteInput()
    fb:refreshPartial(0, 0, 600, 800)
    advance(200)
    check(redraws == 4, "…it shows with the next page turn, in the same refresh")
    advance(60000)
    fb:refreshUI(500, 0, 100, 30)
    advance(300 * 1000 - 1)
    check(redraws == 4, "…or")
    advance(1)
    check(redraws == 5, "…after five minutes at the latest")
    -- a big change nobody asked for (a dialog popping up, a download done): soon
    advance(60000)
    fb:refreshUI(50, 200, 500, 400)
    advance(150)
    check(redraws == 6, "a big change without a tap (a dialog): refreshed 150 ms later")
    advance(60000)
    fb:refreshFlashUI(100, 100, 50, 50)
    advance(150)
    check(redraws == 7, "a flashing refresh asked for: also soon")
    -- a popup that opens by itself (a download's progress): soon; its progress bar now and then
    advance(60000)
    local popup = {}
    top = popup
    local before = redraws
    fb:refreshUI(100, 300, 400, 120)
    advance(150)
    check(redraws == before + 1, "a popup opening by itself (a download started from the Grimmory tab): shown at once")
    for _i = 1, 20 do advance(500); fb:refreshUI(120, 380, 360, 20) end -- (its bar, every 0.5 s for 10 s)
    check(redraws == before + 3, "…its progress bar: about every 4 s, not every update (" .. (redraws - before) .. ")")
    advance(5000)
    check(redraws == before + 4, "…and its last change shows")
    top = screen_under
    fb:refreshUI(500, 0, 100, 30)
    advance(60000)
    check(redraws == before + 4, "the popup gone: the clock is back to waiting")
    advance(300 * 1000)
    -- before sleeping, and on exit: right away
    advance(60000)
    fb:refreshUI(500, 0, 100, 30)
    local at = redraws
    fb:flush()
    check(redraws == at + 1 and timer == nil, "flush (before sleep): refreshed at once, nothing left waiting")
    fb:flush()
    check(redraws == at + 1, "…and nothing to refresh: no refresh")
    fb:refreshUI(500, 0, 100, 30)
    fb:close()
    check(redraws == at + 2, "on exit: what's waiting is refreshed")
end

------------------------------------------------------------------ no flash
print("e-ink refreshes without a flash")
do
    local pans, redraws = 0, 0
    local fakeHW = { EINK_W = 600, EINK_H = 800, direct = false, partial = true }
    function fakeHW:open() return self end
    function fakeHW:einkStage() end
    function fakeHW:einkRedraw() redraws = redraws + 1 end
    function fakeHW:einkPan() pans = pans + 1 end
    function fakeHW:close() end
    local real_hw = package.loaded["device/nook/display_hw"]
    package.loaded["device/nook/display_hw"] = fakeHW
    package.loaded["device/nook/framebuffer"] = nil
    local FB = require("device/nook/framebuffer")
    local fb = FB:new{ device = { getDeviceScreenDPI = function() return 167 end }, debug = function() end }
    package.loaded["device/nook/display_hw"] = real_hw
    local time = require("ui/time")
    local now, timer = 0, nil
    fb.now = function() return time.ms(now) end
    fb.topWidget = function() return { covers_fullscreen = true } end
    fb.schedule = function(this, ms, fn)
        this.scheduled = fn
        timer = fn and { at = now + ms, fn = fn } or nil
    end
    local function advance(ms)
        local target = now + ms
        while timer and timer.at <= target do
            now = timer.at
            local t = timer
            timer = nil
            t.fn()
        end
        now = target
    end
    advance(10000)
    fb:noteInput()
    fb:refreshFast(100, 700, 80, 40)
    advance(60)
    fb:refreshUI(0, 0, 600, 500)
    advance(200)
    check(pans == 1 and redraws == 0, "a tap moving the selection, and what it changes: one refresh, no flash")
    advance(60000)
    fb:refreshUI(500, 0, 100, 30)
    advance(200)
    check(pans == 2 and redraws == 0, "the clock changing while you read: shown soon, without a flash (no waiting for one)")
    fb:refreshFull(0, 0, 600, 800)
    advance(200)
    check(pans == 2 and redraws == 1, "a full refresh asked for (a page turn every so often, against ghosting): the kernel's redraw, with its flash")
    fb:noteInput()
    fb:refreshUI(0, 0, 100, 100)
    fb:refreshFlashUI(0, 0, 600, 800)
    advance(200)
    check(pans == 2 and redraws == 2, "a flash and a small update in one refresh: just the redraw (it shows both)")
    fb:refreshUI(0, 0, 100, 100)
    fb:close()
    check(pans == 3, "on exit: what's waiting is refreshed")
end

-- the start script: the old way back with a file (no build needed)
do
    local f = assert(io.open(REPO .. "/platform/nook/gzreader.sh"))
    local line
    for l in f:lines() do if l:find("eink-flash", 1, true) and not l:match("^%s*#") then line = l end end
    f:close()
    local dir = os.tmpname()
    os.remove(dir)
    os.execute("mkdir -p " .. dir)
    local function mode()
        local p = io.popen("GZ=" .. dir .. " sh -c '" .. line .. "; echo \"${GZ_NOOK_EPD:-kernel}\"'")
        local out = p:read("*l")
        p:close()
        return out
    end
    local without = mode()
    io.open(dir .. "/eink-flash", "w"):close()
    local with = mode()
    os.execute("rm -rf " .. dir)
    check(line and without == "kernel" and with == "flash", "start script: /data/gzreader/eink-flash there → every refresh a full redraw (" .. tostring(without) .. ", " .. tostring(with) .. ")")
end

------------------------------------------------------------------ lcd touch
print("colour screen touches")
local LCD = require("device/nook/lcd")
local lcd = LCD:new{ hw = nil }
lcd.range = { x = { 0, 4095 }, y = { 0, 4095 } }
local got
lcd:setTouchHandler(function(g) got = g; return "Press" end)
local keys = {}
local input = {
    nook_virtual_codes = { Press = 28 },
    handleKeyBoardEv = function(_, ev) keys[#keys + 1] = ev.code .. ":" .. ev.value; return { code = ev.code, value = ev.value } end,
}
local t = 1000
local function ev(type_, code, value, dt)
    t = t + (dt or 0)
    return lcd:onInputEvent(input, { type = type_, code = code, value = value, time = { sec = math.floor(t), usec = math.floor((t % 1) * 1e6) } })
end
local function touch(x1, y1, x2, y2, dur)
    ev(3, 0, x1); ev(3, 1, y1); ev(3, 24, 100); ev(1, 330, 1); ev(0, 0, 0)
    if x2 then ev(3, 0, x2, dur / 2); ev(3, 1, y2); ev(0, 0, 0) end
    ev(3, 24, 0, dur / 2); ev(1, 330, 0)
    return ev(0, 0, 0)
end
local out = touch(2048, 2048, nil, nil, 0.1)
check(got and got.kind == "tap" and got.x == 240 and got.y == 72, "tap in the middle: 240, 72")
check(out and #out == 2 and keys[1] == "28:1" and keys[2] == "28:0", "the handler's key name → a press and release of its code")
touch(3500, 2048, 500, 2048, 0.3)
check(got.kind == "swipe" and got.dir == "west", "right to left: swipe west")
touch(2048, 3800, 2048, 300, 0.3)
check(got.kind == "swipe" and got.dir == "north", "bottom to top: swipe north")
touch(1000, 1000, nil, nil, 1.4)
check(got.kind == "hold", "a second on one spot: hold")
lcd.flip_x = true
touch(0, 0, nil, nil, 0.1)
check(got.x == 479 and got.y == 0, "mirrored left-right (setting)")
lcd.flip_x, lcd.swap_xy = false, true
touch(0, 4095, nil, nil, 0.1)
check(got.x == 479 and got.y == 0, "across and down swapped (setting)")
lcd.swap_xy = false
lcd.on = false
got = nil
out = touch(2048, 2048, nil, nil, 0.1)
check(got == nil and out == nil and lcd.on, "a touch while dark only lights the screen")

------------------------------------------------------------------ Simple Touch
print("Nook Simple Touch: e-ink area updates")
local NST = require("device/nook/framebuffer_nst")
local got_req, got = nil, {}
local fake = setmetatable({ bb = page, fd = 5, area = ffi.new("struct gz_omap3epfb_update_area"),
    ioctl = function(fd, req, a)
        got_req = req
        got = { fd = fd, a.x0, a.y0, a.x1, a.y1, a.wvfid, a.threshold }
        return 0
    end }, { __index = NST })
fake:refreshUIImp(10, 20, 30, 40)
check(got_req == 0xC0184F83, "OMAP3EPFB_IO_REQ_AREA_UPDATE = _IOWR('O', 0x83, 24 bytes)")
check(got.fd == 5 and got[1] == 10 and got[2] == 20 and got[3] == 39 and got[4] == 59, "area: first and last pixel (10, 20)-(39, 59)")
check(got[5] == 1 and got[6] == 0, "page / UI refresh: GU waveform, grey (threshold 0)")
fake:refreshFullImp(0, 0, 600, 800)
check(got[5] == 0 and got[3] == 599 and got[4] == 799, "full refresh: GC, whole screen")
fake:refreshFastImp(0, 0, 10, 10)
check(got[5] == 2, "fast: DU")
fake:refreshUIImp(590, 790, 50, 50)
check(got[3] == 599 and got[4] == 799, "clipped to the screen")

-- What B&N's kernel does with an area update before it is shown (firmware
-- 1.2.2's, disassembled: user_update, batch_update, process_area), and so
-- what GZreader sets while it runs and puts back at the end.
print("Nook Simple Touch: the Nook's own e-ink settings, taken and put back")
;(function()
    require("ffi/linux_fb_h")
    local PAGE = 1200 * 800
    local real_parent = NST.parent
    -- a Nook as Android leaves it: page flips off (its own libui does that),
    -- one of its two pages shown, a flash from 85% after 100 ms, regions in use
    local function nook(o)
        local n = { sysfs = o.sysfs, log = {}, yoffset = o.yoffset, regions = o.regions or {}, has_regions = o.has_regions ~= false,
            android = ffi.new("uint8_t[?]", PAGE), mem = ffi.new("uint8_t[?]", PAGE) }
        ffi.fill(n.android, PAGE, 0x5A)
        ffi.copy(n.mem, n.android, PAGE)
        local function note(what) n.log[#n.log + 1] = what end
        n.screen = setmetatable({
            fd = 5, bb = page, device_node = "/nowhere/fb0",
            sys = {
                read = function(name) return n.sysfs[name] end,
                write = function(name, value) n.sysfs[name] = tostring(value); note(name .. "=" .. tostring(value)); return true end,
            },
            peek = function(_fd, size)
                note("peek " .. size)
                local copy = ffi.new("uint8_t[?]", size)
                ffi.copy(copy, n.mem, size)
                return copy
            end,
            ioctl = function(_fd, req, a)
                if req == NST.FBIOPUT_VSCREENINFO then
                    n.yoffset = tonumber(a.yoffset)
                    note("show row " .. n.yoffset .. (n.sysfs.pgflip_refresh == "1" and " (a flip: refreshed)" or ""))
                elseif req == NST.GET_REGION then
                    if not n.has_regions then return -1 end
                    local r = n.regions[tonumber(a.index)]
                    if r then a.effect, a.area.x0, a.area.y0, a.area.x1, a.area.y1, a.area.wvfid, a.area.threshold = unpack(r) end
                elseif req == NST.RESET_REGION then
                    if not n.has_regions then return -1 end
                    note("reset regions " .. tonumber(a))
                    n.regions = {}
                elseif req == NST.SET_REGION then
                    n.regions[tonumber(a.index)] = { a.effect, a.area.x0, a.area.y0, a.area.x1, a.area.y1, a.area.wvfid, a.area.threshold }
                    note("region " .. tonumber(a.index))
                elseif req == NST.REQ_AREA_UPDATE then
                    -- (the kernel marks the request with the page shown; the daemon reads that page)
                    note(("update %d,%d-%d,%d wvf %d page %d%s"):format(a.x0, a.y0, a.x1, a.y1, a.wvfid, n.yoffset == 0 and 0 or 1,
                        n.mem[0] == 0x5A and " (Android's picture)" or ""))
                end
                return 0
            end,
        }, { __index = NST })
        -- the base class: reads the layout, asks the driver, maps the screen and paints it white
        NST.parent = {
            init = function(self)
                local finfo, vinfo = ffi.new("struct fb_fix_screeninfo"), ffi.new("struct fb_var_screeninfo")
                finfo.line_length, vinfo.xres, vinfo.yres, vinfo.yoffset, vinfo.activate = 1200, 600, 800, n.yoffset, 16
                self:fbinfoOverride(finfo, vinfo)
                self._vinfo, self.data = vinfo, n.mem
                ffi.fill(n.mem, PAGE, 0xFF)
                note("mapped")
            end,
            close = function(_self, reinit) note(reinit and "closed to reopen" or "closed") end,
        }
        return n
    end
    local function at(n, what)
        for i, line in ipairs(n.log) do if line == what then return i end end
    end

    local n = nook{ sysfs = { pgflip_refresh = "0", epd_percent = "85", epd_delay = "100" }, yoffset = 800,
        regions = { [2] = { 1, 0, 0, 599, 30, 2, 0 }, [5] = { 2, 0, 700, 599, 799, 3, 8 } } }
    local s = n.screen
    s:init()
    check(n.sysfs.pgflip_refresh == "0" and at(n, "pgflip_refresh=0") == 1, "page flips off, first (Android has them off; area updates are dropped while they're on)")
    check(n.sysfs.epd_percent == "0" and n.sysfs.epd_delay == "0",
        "no flash forced on a big update, none held back 100 ms (init.rc's epd_percent 85 and epd_delay 100 → 0)")
    check(n.yoffset == 0 and at(n, "show row 0") and not at(n, "show row 0 (a flip: refreshed)"),
        "the page GZreader draws on is the one shown: FBIOPUT_VSCREENINFO with yoffset 0 (the driver has no pan), after page flips are off")
    check(at(n, "peek " .. PAGE) < at(n, "mapped") and at(n, "show row 0") < at(n, "mapped"),
        "…and Android's picture on that page is copied before the screen is mapped and painted white")
    check(at(n, "reset regions 255") and next(n.regions) == nil and #s.was.regions == 2,
        "Android's regions (they'd give our updates their own waveforms) reset, the two in use kept")
    s:refreshUIImp(0, 0, 600, 800)
    check(n.log[#n.log] == "update 0,0-599,799 wvf 1 page 0", "a page turn: GU on the page GZreader drew")
    s:close(true)
    check(n.log[#n.log] == "closed to reopen" and s.was and n.sysfs.pgflip_refresh == "0", "the base class closing to reopen (a rotation): nothing given back")
    local before = #n.log
    s:close()
    local given = {}
    for i = before + 1, #n.log do given[#given + 1] = n.log[i] end
    check(n.mem[0] == 0x5A and n.mem[PAGE - 1] == 0x5A, "closing: Android's picture back on the page GZreader drew on")
    check(table.concat(given, "; ") == "show row 800; update 0,0-599,799 wvf 0 page 1 (Android's picture); region 2; region 5; "
        .. "epd_delay=100; epd_percent=85; pgflip_refresh=0; closed",
        "…the page it was showing, one flashing refresh of it, its regions, then its settings")
    check(n.regions[5][6] == 3 and n.regions[5][7] == 8 and n.regions[2][1] == 1 and s.was == nil, "the regions as they were (effect, rectangle, waveform, threshold)")
    s:close()
    check(n.log[#n.log] == "closed" and n.log[#n.log - 1] == "closed", "closed twice: given back once")

    -- page flips still on (the kernel's own setting: started before Android's screen), its second page shown
    n = nook{ sysfs = { pgflip_refresh = "1", epd_percent = "85", epd_delay = "100" }, yoffset = 800 }
    s = n.screen
    s:init()
    check(at(n, "pgflip_refresh=0") < at(n, "show row 0") and not at(n, "show row 0 (a flip: refreshed)"),
        "page flips on: switched off before the page is chosen (choosing it would have refreshed the screen)")
    s:close()
    check(n.sysfs.pgflip_refresh == "1" and at(n, "show row 800") < at(n, "pgflip_refresh=1") and not at(n, "show row 800 (a flip: refreshed)"),
        "…and on again last, after the page it was showing is back")

    -- Android was showing its first page; a firmware from before regions and the flash settings
    n = nook{ sysfs = { pgflip_refresh = "0" }, yoffset = 0, has_regions = false }
    s = n.screen
    s:init()
    check(not at(n, "show row 0") and n.sysfs.epd_percent == nil and n.sysfs.epd_delay == nil and #s.was.regions == 0,
        "already on the first page, no epd_percent / epd_delay, no regions: nothing else is changed")
    s:close()
    check(n.sysfs.pgflip_refresh == "0" and n.mem[0] == 0x5A and at(n, "update 0,0-599,799 wvf 0 page 0 (Android's picture)")
        and n.sysfs.epd_percent == nil and not at(n, "show row 0"), "…and closing puts the picture back, with the one refresh")
    NST.parent = real_parent

    -- the page buttons, as the Nook's own key layout has them (TWL4030_Keypad.kl)
    local src = io.open(REPO .. "/frontend/device/nook/touch.lua"):read("*a")
    local n1, n2, n3, n4 = src:match("local KEY_NEXT, KEY_PREVIOUS, KEY_BACK, KEY_MENU = (%d+), (%d+), (%d+), (%d+)")
    local names = { KEY_NEXT = tonumber(n1), KEY_PREVIOUS = tonumber(n2), KEY_BACK = tonumber(n3), KEY_MENU = tonumber(n4) }
    local map = {}
    for key, event in src:gmatch("%[(KEY_%u+)%] = \"(%u%a+)\"") do map[names[key] or key] = event end
    check(map[407] == "RPgFwd" and map[158] == "RPgBack" and map[412] == "LPgFwd" and map[139] == "LPgBack",
        "page buttons: 407 right forward, 158 right back, 412 left forward, 139 left back (a forward and a back on each side)")
end)()

-- Nothing standing in for KOReader's own classes this time: the base class
-- (ffi/framebuffer_linux) and the driver run as they do on the Nook, over a
-- kernel that does what firmware 1.2.2's does with each call (omap3epfb's
-- check_var and set_par, user_update, batch_update and update_area, and the
-- daemon reading the page a request is marked with), down to what ends up on
-- the panel. Only the C calls are replaced (open, ioctl, mmap).
print("Nook Simple Touch: KOReader's screen classes and the driver, over the kernel as its firmware has it")
;(function()
    local bit = require("bit")
    local XRES, YRES, LINE = 600, 800, 1200
    local PAGE = LINE * YRES
    local GC, AUTO = 0, 0x100

    local function kernel(o)
        local k = { yoffset = o.yoffset, sysfs = o.sysfs, regions = o.regions or {}, mask = o.mask or 0,
            updates = {}, dropped = 0, flips = 0 }
        k.mem = ffi.new("uint8_t[?]", 2 * PAGE) -- its two pages
        k.panel = ffi.new("uint8_t[?]", PAGE) -- what the e-ink shows
        local function num(name) return tonumber(k.sysfs[name]) or 0 end
        local function full() return { x0 = 0, y0 = 0, x1 = XRES - 1, y1 = YRES - 1, wvfid = GC, threshold = 0 } end
        -- the daemon: the request's rectangle, from the page it is marked with
        -- (update_area_versatile: the second when yoffset isn't 0)
        local function show(r)
            local from = k.yoffset ~= 0 and 1 or 0
            for y = r.y0, r.y1 do
                ffi.copy(k.panel + y * LINE + r.x0 * 2, k.mem + from * PAGE + y * LINE + r.x0 * 2, (r.x1 - r.x0 + 1) * 2)
            end
            k.updates[#k.updates + 1] = { r.x0, r.y0, r.x1, r.y1, wvf = r.wvfid, page = from }
        end
        -- batch_update: with a delay set, a flash of the whole screen waits
        -- for it, and everything else is skipped while one waits
        local function batch(r)
            if num("epd_delay") > 0 then
                if r.x0 == 0 and r.y0 == 0 and r.x1 == XRES - 1 and r.y1 == YRES - 1 and r.wvfid == GC then k.waiting = r; return end
                if k.waiting then k.dropped = k.dropped + 1; return end
            end
            show(r)
        end
        function k.later() -- (the delay over)
            local r = k.waiting
            k.waiting = nil
            if r then show(r) end
        end
        local function same_line(y) return ffi.string(k.mem + y * LINE, LINE) == ffi.string(k.mem + PAGE + y * LINE, LINE) end
        -- user_update
        local function update(a)
            if num("pgflip_refresh") ~= 0 then k.dropped = k.dropped + 1; return end
            local r = { x0 = a.x0, y0 = a.y0, x1 = a.x1, y1 = a.y1, wvfid = a.wvfid, threshold = a.threshold }
            -- (process_area) inside a region in use: that region's waveform and threshold
            for i = 0, 7 do
                local g = k.regions[i]
                if g and bit.band(k.mask, bit.lshift(1, i)) ~= 0 and r.x0 >= g.x0 and r.y0 >= g.y0 and r.x1 <= g.x1 and r.y1 <= g.y1 then
                    r.wvfid, r.threshold = g.wvfid, g.threshold
                    return batch(r)
                end
            end
            -- "AUTO": from epd_percent of the screen up, the two pages are
            -- compared, and where they differ over that much (the same lines
            -- at the top and at the bottom are few enough) it becomes a flash
            -- of the whole screen
            local percent = num("epd_percent")
            if percent > 0 and math.floor(100 * (r.x1 - r.x0) * (r.y1 - r.y0) / ((XRES - 1) * (YRES - 1))) >= percent then
                local top, bottom = 0, 0
                while top < YRES and same_line(top) do top = top + 1 end
                while YRES - 1 - bottom > top and same_line(YRES - 1 - bottom) do bottom = bottom + 1 end
                if top + bottom <= math.floor(YRES * (100 - percent) / 100) then r = full() end
            end
            batch(r)
        end
        k.C = setmetatable({
            open = function() k.open = true; return 7 end,
            close = function() k.open = false; return 0 end,
            mmap = function(_addr, len, _prot, _flags, fd, offset)
                if fd ~= 7 or offset ~= 0 or len > 2 * PAGE + 4096 then return ffi.cast("void *", -1) end
                return ffi.cast("void *", k.mem)
            end,
            munmap = function() return 0 end,
            ioctl = function(fd, req, a)
                if fd ~= 7 or not k.open then return -1 end
                if req == 0x4602 then -- FBIOGET_FSCREENINFO
                    ffi.copy(a.id, "omap3epfb")
                    a.line_length, a.smem_len, a.type = LINE, 2 * PAGE, 0
                elseif req == 0x4600 then -- FBIOGET_VSCREENINFO
                    a.xres, a.yres, a.xres_virtual, a.yres_virtual, a.bits_per_pixel = XRES, YRES, XRES, 2 * YRES, 16
                    a.yoffset, a.activate = k.yoffset, 16 -- (Android's last FB_ACTIVATE_VBL)
                elseif req == 0x4601 then -- FBIOPUT_VSCREENINFO: fb_set_var → check_var, set_par
                    if a.xres ~= XRES or a.yres ~= YRES then return -1 end
                    local y = tonumber(a.yoffset)
                    if y ~= 0 and y ~= YRES then y = 0; a.yoffset = 0 end
                    if y ~= k.yoffset then
                        k.yoffset = y
                        -- (a page flip, when those refresh: the whole screen, by itself)
                        if num("pgflip_refresh") ~= 0 then k.flips = k.flips + 1; local r = full(); r.wvfid = AUTO; show(r) end
                    end
                elseif req == 0x4606 then -- FBIOPAN_DISPLAY: the driver has none
                    return -1
                elseif req == 0xC0184F83 then
                    update(a)
                elseif req == 0xC0205281 then -- region: get
                    local g = k.regions[tonumber(a.index)]
                    a.effect = 0
                    if g and bit.band(k.mask, bit.lshift(1, tonumber(a.index))) ~= 0 then
                        a.effect, a.area.x0, a.area.y0, a.area.x1, a.area.y1, a.area.wvfid, a.area.threshold =
                            g.effect, g.x0, g.y0, g.x1, g.y1, g.wvfid, g.threshold
                    end
                elseif req == 0x40205280 then -- region: set
                    local i = tonumber(a.index)
                    k.regions[i] = { effect = tonumber(a.effect), x0 = tonumber(a.area.x0), y0 = tonumber(a.area.y0), x1 = tonumber(a.area.x1),
                        y1 = tonumber(a.area.y1), wvfid = tonumber(a.area.wvfid), threshold = tonumber(a.area.threshold) }
                    k.mask = bit.bor(k.mask, bit.lshift(1, i))
                elseif req == 0xC0045282 then -- regions: reset (the value itself, a bit for each)
                    -- (C's "..." takes a Lua number as a double: the mask has to come as an integer)
                    if type(a) ~= "cdata" then k.mask_as_number = true end
                    k.mask = bit.band(k.mask, bit.bnot(tonumber(a)))
                else
                    return -1
                end
                return 0
            end,
        }, { __index = ffi.C })
        return k
    end
    -- the driver and its base class loaded anew, with that kernel under them
    local function screen_for(k)
        local names = { "ffi", "ffi/framebuffer_linux", "device/nook/framebuffer_nst" }
        local kept = {}
        for i, name in ipairs(names) do kept[i] = package.loaded[name]; package.loaded[name] = nil end
        package.loaded["ffi"] = setmetatable({ C = k.C }, { __index = ffi })
        local Screen = require("device/nook/framebuffer_nst")
        for i, name in ipairs(names) do package.loaded[name] = kept[i] end
        Screen.sys = {
            read = function(name) return k.sysfs[name] end,
            write = function(name, value) k.sysfs[name] = tostring(value); return true end,
        }
        return Screen
    end
    local function all(p, byte) return ffi.string(p, PAGE) == string.rep(string.char(byte), PAGE) end
    local function last(k) return k.updates[#k.updates] or {} end

    -- A Nook as Android leaves it: its second page shown (0x22; the first
    -- holds the picture before, 0x11), page flips off, a flash from 85% of
    -- the screen after 100 ms, a region in use over the whole screen (black
    -- and white, A2).
    local function android(o)
        local k = kernel{ yoffset = o.yoffset, sysfs = { pgflip_refresh = o.pgflip or "0", epd_percent = "85", epd_delay = "100" },
            regions = o.region and { [3] = { effect = 1, x0 = 0, y0 = 0, x1 = 599, y1 = 799, wvfid = 3, threshold = 8 } } or {},
            mask = o.region and 8 or 0 }
        ffi.fill(k.mem, PAGE, 0x11)
        ffi.fill(k.mem + PAGE, PAGE, 0x22)
        ffi.copy(k.panel, k.mem + (o.yoffset ~= 0 and PAGE or 0), PAGE)
        k.open = true
        return k
    end

    -- what that kernel did with a page as GZreader used to send it (drawn on
    -- the first page, one GU update of the whole screen, nothing else set)
    local k = android{ yoffset = 800 }
    ffi.fill(k.mem, PAGE, 0xFF)
    local a = ffi.new("struct gz_omap3epfb_update_area", 0, 0, 599, 799, 1, 0)
    k.C.ioctl(7, 0xC0184F83, a)
    check(#k.updates == 0 and k.waiting and k.waiting.wvfid == GC, "before: a page turn (GU, the whole screen) was held back 100 ms and made a flash (85% or more, the pages differing)")
    a.x0, a.y0, a.x1, a.y1, a.wvfid = 10, 10, 59, 29, 2
    k.C.ioctl(7, 0xC0184F83, a)
    check(k.dropped == 1, "…an update sent while it waited was dropped")
    k.later()
    check(last(k).wvf == GC and last(k).page == 1 and all(k.panel, 0x22),
        "…and with Android's second page the one shown, the daemon read that one: the Nook's picture stayed on the screen")

    k = android{ yoffset = 800, region = true }
    local Screen = screen_for(k)
    local s = Screen:new{ device = {}, debug = function() end }
    check(k.open and s.fd == 7 and s.screen_size.w == 600 and s.screen_size.h == 800 and s.fb_bpp == 16, "now: the screen opens (600 × 800, 16 bits)")
    check(k.yoffset == 0 and #k.updates == 0 and k.flips == 0 and all(k.panel, 0x22),
        "the first page is the one shown, and choosing it refreshed nothing (the Nook's picture until GZreader's first)")
    check(all(k.mem, 0xFF) and all(k.mem + PAGE, 0x22), "GZreader's page is white to start with; Android's other page isn't touched")
    check(k.sysfs.pgflip_refresh == "0" and k.sysfs.epd_percent == "0" and k.sysfs.epd_delay == "0" and k.mask == 0 and not k.mask_as_number,
        "no flash forced, nothing held back, no region in use (the mask given as an integer)")
    s.bb:paintRect(0, 0, 600, 800, BB.COLOR_BLACK)
    s:refreshPartial(0, 0, 600, 800)
    local u = last(k)
    check(#k.updates == 1 and u[1] == 0 and u[2] == 0 and u[3] == 599 and u[4] == 799 and u.wvf == 1 and u.page == 0 and not k.waiting,
        "a page turn: one GU update of the whole screen, from GZreader's page, at once")
    check(all(k.panel, 0x00), "…and the page is on the panel")
    s.bb:paintRect(100, 200, 50, 20, BB.COLOR_WHITE)
    s:refreshFast(100, 200, 50, 20)
    u = last(k)
    check(#k.updates == 2 and u[1] == 100 and u[2] == 200 and u[3] == 149 and u[4] == 219 and u.wvf == 2 and k.dropped == 0
        and k.panel[200 * LINE + 100 * 2] == 0xFF and k.panel[200 * LINE + 99 * 2] == 0x00 and k.panel[220 * LINE + 100 * 2] == 0x00,
        "a small fast update: DU, its own rectangle (not Android's region's A2), only that part of the panel")
    s:close()
    u = last(k)
    check(#k.updates == 3 and u.wvf == GC and u.page == 1 and u[3] == 599 and u[4] == 799 and all(k.panel, 0x22),
        "closing: the Nook's picture back on the panel, with one flashing refresh")
    check(k.yoffset == 800 and all(k.mem, 0x11) and all(k.mem + PAGE, 0x22), "…Android's two pages as they were, its second the one shown")
    check(k.sysfs.pgflip_refresh == "0" and k.sysfs.epd_percent == "85" and k.sysfs.epd_delay == "100" and k.mask == 8
        and k.regions[3].wvfid == 3 and k.regions[3].threshold == 8 and k.regions[3].y1 == 799 and not k.open,
        "…its settings and its region back, the screen closed")

    -- the kernel's own setting (page flips refresh), the first page shown
    k = android{ yoffset = 0, pgflip = "1" }
    Screen = screen_for(k)
    s = Screen:new{ device = {}, debug = function() end }
    s.bb:paintRect(0, 0, 600, 800, BB.COLOR_BLACK)
    s:refreshUI(0, 0, 600, 800)
    check(k.dropped == 0 and last(k).wvf == 1 and last(k).page == 0 and all(k.panel, 0x00) and k.flips == 0,
        "page flips refreshing (updates were dropped then): off while GZreader runs, its page shown")
    s:close()
    check(k.sysfs.pgflip_refresh == "1" and k.flips == 0 and k.yoffset == 0 and all(k.panel, 0x11) and all(k.mem, 0x11) and last(k).wvf == GC,
        "…and on again at the end, after the Nook's picture is back")
end)()

------------------------------------------------------------------ ZenOS's paths
print("ZenOS's paths on a Nook (no /storage)")
do
    local real_lfs = package.loaded["libs/libkoreader-lfs"]
    local function paths(has_storage)
        package.loaded["libs/libkoreader-lfs"] = { attributes = function(p, what)
            if p == "/storage/emulated/0" and has_storage then return what == "mode" and "directory" or {} end
        end }
        local P = dofile(REPO .. "/plugins/zenos.koplugin/common/paths.lua")
        return P
    end
    local nook = paths(false)
    check(nook.normPath("/sdcard/GZreader") == "/sdcard/GZreader" and nook.normPath("/sdcard") == "/sdcard",
        "the Nook's /sdcard (the microSD card) stays /sdcard: the Downloads tab opens GZreader's folder")
    local android = paths(true)
    check(android.normPath("/sdcard/GZreader") == "/storage/emulated/0/GZreader", "modern Android: /sdcard is still /storage/emulated/0")
    package.loaded["libs/libkoreader-lfs"] = real_lfs
end

------------------------------------------------------------------ Wi-Fi power saving
print("Nook 1st Edition: Wi-Fi power saving (no iwconfig on Android 1.5)")
do
    local W = require("device/nook/wifi_power")
    check(ffi.sizeof("struct gz_iwreq") == 32 and ffi.offsetof("struct gz_iw_param", "disabled") == 5,
        "struct iwreq as the kernel has it (32 bytes; iw_param.disabled at 5)")
    local power_off, calls = false, {}
    local real = W.C
    W.C = setmetatable({
        socket = function() return 7 end,
        close = function() return 0 end,
        strerror = function() return ffi.cast("char *", "nope") end,
        ioctl = function(fd, req, r)
            calls[#calls + 1] = { req = req, name = ffi.string(r.name), disabled = r.u.power.disabled }
            if req == 0x8B2D then r.u.power.disabled = power_off and 1 or 0 end
            if req == 0x8B2C then power_off = r.u.power.disabled == 1 end
            return 0
        end,
    }, { __index = real })
    check(W.get("eth0") == "on", "power saving on (as the Nook leaves it)")
    check(W.set("eth0", false) and power_off and calls[2].req == 0x8B2C and calls[2].name == "eth0" and calls[2].disabled == 1,
        "switched off: SIOCSIWPOWER on eth0 with disabled = 1 (iwconfig eth0 power off)")
    check(W.get("eth0") == "off", "…and reads back off")
    -- a Kindle's driver that describes "on" as a mode, and wants that back (gzreader_wifips.lua)
    local written = {}
    W.C = setmetatable({
        socket = function() return 7 end,
        close = function() return 0 end,
        strerror = function() return ffi.cast("char *", "nope") end,
        ioctl = function(fd, req, r)
            if req == 0x8B2D then r.u.power.disabled = 0; r.u.power.value = 2; r.u.power.flags = 0x1004 end
            if req == 0x8B2C then written[#written + 1] = { disabled = r.u.power.disabled, value = r.u.power.value, flags = r.u.power.flags } end
            return 0
        end,
    }, { __index = real })
    local st, why, how = W.get("wlan0")
    check(st == "on" and why == nil and type(how) == "table" and how.value == 2 and how.flags == 0x1004 and how.fixed == 0,
        "get also answers how the driver describes \"on\" (its value and flags)")
    W.set("wlan0", true, how)
    check(written[1].disabled == 0 and written[1].value == 2 and written[1].flags == 0x1004, "\"on\" can be given back as the driver described it")
    W.set("wlan0", false, how)
    check(written[2].disabled == 1 and written[2].value == 0 and written[2].flags == 0, "\"off\" is disabled = 1 and nothing else")
    W.set("wlan0", true)
    check(written[3].disabled == 0 and written[3].value == 0 and written[3].flags == 0, "a plain \"on\" as before")
    W.C = setmetatable({ ioctl = function() return -1 end, socket = function() return 7 end, close = function() return 0 end,
        strerror = function() return ffi.cast("char *", "Operation not supported") end }, { __index = real })
    local real_errno, real_exists, real_popen = W.errno, W.exists, W.popen
    W.errno = function() return 95 end
    W.exists = function() return false end
    W.popen = function() error("no iw here: nothing is started") end
    local st, err = W.get("eth0")
    check(st == nil and err == "Operation not supported", "a driver that can't: says why")
    check(W.set("eth0", false) == nil and next(W.via_iw) == nil, "…and can't be set (no iw on the device either)")

    -- the Paperwhite 3: no wireless extensions for it in its cfg80211, nl80211 through the Kindle's own iw
    local ran, ps, iw_says = {}, "on", nil
    W.iw_bin = nil
    W.exists = function(path) return path == "/usr/sbin/iw" end
    W.popen = function(cmd, mode)
        ran[#ran + 1] = cmd
        local out = iw_says
        if not out then
            local to = cmd:match("set power_save (%a+)")
            if to then ps = to; out = "" else out = "Power save: " .. ps .. "\n" end
        end
        return { read = function() return out end, close = function() return true end }
    end
    local st2, why2, how2 = W.get("wlan0")
    check(st2 == "on" and why2 == nil and how2 == nil and ran[1] == "/usr/sbin/iw dev wlan0 get power_save 2>&1" and W.via_iw.wlan0 == true,
        "Paperwhite 3: the ioctl isn't supported, so iw is asked (iw dev wlan0 get power_save)")
    check(W.set("wlan0", false) == true and ps == "off" and ran[2] == "/usr/sbin/iw dev wlan0 set power_save off 2>&1",
        "off through iw (iw dev wlan0 set power_save off)")
    check(W.get("wlan0") == "off", "…and reads back off")
    check(W.set("wlan0", true, { value = 2, flags = 4100 }) == true and ps == "on" and ran[4] == "/usr/sbin/iw dev wlan0 set power_save on 2>&1",
        "back on (what a wireless-extensions driver would want back doesn't go to iw)")
    iw_says = "command failed: Network is down (-100)\n"
    local st3, why3 = W.get("wlan0")
    check(st3 == nil and why3 == "iw: command failed: Network is down (-100)", "Wi-Fi off: unknown, with iw's own words")
    local ok3, why4 = W.set("wlan0", false)
    check(ok3 == nil and why4 == "iw: command failed: Network is down (-100)" and ps == "on", "…and nothing set")
    iw_says = nil
    local n = #ran
    check(W.get("wlan0; reboot") == nil and W.set("wlan0; reboot", false) == nil and #ran == n, "only an interface's name ever goes into the command")
    W.via_iw = {}
    W.errno = function() return 19 end -- (ENODEV: Wi-Fi isn't up; nothing to do with wireless extensions)
    n = #ran
    check(W.get("wlan0") == nil and #ran == n and next(W.via_iw) == nil, "another error from the ioctl (no such device) doesn't go to iw")
    W.errno = function() return 95 end
    iw_says = "command failed: Operation not supported (-95)\n"
    local st5, why5 = W.get("wlan0")
    check(st5 == nil and why5 == "Operation not supported (iw: command failed: Operation not supported (-95))" and next(W.via_iw) == nil,
        "a driver that can't through nl80211 either: both reasons, and iw isn't the way from then on")
    local ok5, why6 = W.set("wlan0", false)
    check(ok5 == nil and why6 == why5, "…the same for a set")
    iw_says = nil
    -- …and with a program really started (a stand-in iw that keeps its state in a file)
    local fake = os.tmpname()
    local f = io.open(fake, "w")
    f:write("#!/bin/sh\n# dev <ifname> get|set power_save [on|off]\n"
        .. "if [ \"$3\" = set ]; then echo \"$5\" > \"$0.state\"; exit 0; fi\n"
        .. "echo \"Power save: $(cat \"$0.state\" 2>/dev/null || echo on)\"\n")
    f:close()
    os.execute("chmod +x " .. fake)
    W.errno, W.exists, W.popen, W.iw_bin, W.via_iw = function() return 95 end, real_exists, real_popen, nil, {}
    local real_iw = W.IW
    W.IW = { "/nowhere/iw", fake }
    check(W.get("wlan0") == "on" and W.iw_bin == fake and W.set("wlan0", false) == true and W.get("wlan0") == "off"
        and W.set("wlan0", true) == true and W.get("wlan0") == "on",
        "the same through a real program: read, off, read, on, read")
    os.remove(fake); os.remove(fake .. ".state")
    W.IW = real_iw
    W.errno, W.exists, W.popen, W.iw_bin, W.via_iw = real_errno, real_exists, real_popen, nil, {}
    W.C = real
end

print(string.format("%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
