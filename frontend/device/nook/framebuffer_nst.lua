--[[--
The Nook Simple Touch's e-ink screen (TI OMAP3621, B&N's omap3epfb driver).
First written from the kernel source (github.com/felixhaedicke/nst-kernel,
drivers/video/omap3ep/omap3epfb-user.h); checked since against the kernel of
B&N's last firmware (1.2.2: Linux 2.6.29-omap1 of May 2017) and its e-ink
daemon (/system/bin/omap-edpd.elf), both disassembled.

An ordinary Linux framebuffer (/dev/graphics/fb0, 600 × 800, RGB565, with
room for two pages) that GZreader draws on; each refresh is an area update
ioctl with a waveform:

    OMAP3EPFB_IO_REQ_AREA_UPDATE = _IOWR('O', 0x83, struct omap3epfb_update_area)
    struct omap3epfb_update_area { x0, y0, x1, y1 (last pixel), wvfid, threshold }
    waveforms: GC 0 (flash, cleans), GU 1 (grey, no flash), DU 2 (fast), A2 3, GL 4
    threshold: 0 grey; 1–17 black and white, cut at that level

What that kernel does with a request before it reaches the daemon
(omap3epfb_ioctl → user_update → batch_update → omap3epfb_update_area), and
so what GZreader sets for as long as it runs, and puts back when it closes:

- pgflip_refresh (sysfs). 1, the kernel's own setting: a new yoffset
  (FBIOPUT_VSCREENINFO) refreshes the whole screen by itself, and area
  updates are dropped. Android's libui switches it off when its screen
  starts ("EPD Page flip mode switched off") and sends area updates like
  ours, so a running Nook has 0; GZreader writes 0 all the same.
- Which page is shown. The memory holds two pages and Android flips between
  them before each of its updates, so it leaves either. The driver has no
  pan (FBIOPAN_DISPLAY answers EINVAL); a request is marked with the page to
  read (the second when yoffset isn't 0: wvfid's bit 16), and the daemon
  reads that one. GZreader draws on the first: FBIOPUT_VSCREENINFO with
  yoffset 0. (Left at the second, the screen went on showing Android's
  picture.)
- epd_percent and epd_delay (sysfs; init.rc sets 85 and 100: "AUTO mode").
  An update of 85% of the screen or more is compared with the other page,
  and when they differ over that much it becomes a flashing (GC) refresh of
  the whole screen, sent 100 ms later, with every other update dropped while
  it waits. For Android the other page is the picture before; for GZreader
  it is Android's last one, so that was every page turn. 0 and 0: each
  update as it was asked for, at once.
- Regions (8; Android's EpdService sets them for its windows). An update
  that falls inside an active one takes that region's waveform and
  threshold, and sometimes its rectangle. Read, to put them back, and reset.

The page GZreader draws on is one of Android's two, so its picture is kept
and put back at the end, and Android's screen is refreshed once before the
settings above go back.
]]

local ffi = require("ffi")
local bit = require("bit")
local logger = require("logger")
local C = ffi.C

pcall(ffi.cdef, [[
struct gz_omap3epfb_update_area { unsigned int x0, y0, x1, y1, wvfid, threshold; };
struct gz_omap3epfb_region { unsigned int index, effect; struct gz_omap3epfb_update_area area; };
]])

local REQ_AREA_UPDATE = 0xC0184F83 -- _IOWR('O', 0x83, 24 bytes)
local SET_REGION = 0x40205280 -- _IOW('R', 0x80, 32 bytes)
local GET_REGION = 0xC0205281 -- _IOWR('R', 0x81, 32 bytes): index in, the region out
local RESET_REGION = 0xC0045282 -- _IOWR('R', 0x82, int); the argument is the value itself, a bit for each region
local FBIOPUT_VSCREENINFO = 0x4601
local REGIONS = 8
local WVF = { gc = 0, gu = 1, du = 2, a2 = 3, gl = 4 }
local SYSFS = "/sys/class/graphics/fb0"

local function sysWrite(name, value)
    local f = io.open(SYSFS .. "/" .. name, "w")
    if not f then return false end
    f:write(tostring(value))
    f:close()
    return true
end
local function sysRead(name)
    local f = io.open(SYSFS .. "/" .. name, "r")
    if not f then return nil end
    local s = f:read("*l")
    f:close()
    return s
end

--- A copy of the framebuffer's first `size` bytes, or nil.
local function peek(fd, size)
    local len = bit.band(size + 4095, -4096)
    local map = C.mmap(nil, len, C.PROT_READ, C.MAP_SHARED, fd, 0)
    if tonumber(ffi.cast("intptr_t", map)) == C.MAP_FAILED then return nil end
    local copy = ffi.new("uint8_t[?]", size)
    ffi.copy(copy, map, size)
    C.munmap(map, len)
    return copy
end

local framebuffer = {
    device_node = "/dev/graphics/fb0",
    -- (a test replaces these)
    ioctl = function(...) return C.ioctl(...) end,
    sys = { read = sysRead, write = sysWrite },
    peek = peek,
}

function framebuffer:init()
    local f = io.open(self.device_node, "r")
    if f then f:close() else self.device_node = "/dev/fb0" end
    local sys = self.sys
    -- what the Nook had, to put back (close)
    local was = { pgflip = sys.read("pgflip_refresh"), percent = sys.read("epd_percent"), delay = sys.read("epd_delay") }
    self.was = was
    -- our refreshes, not the page flips' (Android has it off already; first all the same: with it on,
    -- choosing the page below would refresh the screen)
    sys.write("pgflip_refresh", 0)
    -- each refresh as asked, at once
    if was.percent then sys.write("epd_percent", 0) end
    if was.delay then sys.write("epd_delay", 0) end
    framebuffer.parent.init(self) -- (asks fbinfoOverride below before it maps the screen)
    self.area = ffi.new("struct gz_omap3epfb_update_area")
    self:takeRegions()
    logger.info("nook touch: e-ink", self.device_node, "page flips were", tostring(was.pgflip),
        "; page shown was at row", tostring(was.yoffset), "; a flash from", tostring(was.percent), "% of the screen, after",
        tostring(was.delay), "ms; regions in use:", was.regions and #was.regions or 0)
end

--- The base class has just read the screen's layout and is about to map it
--- (and paint it white): Android's picture on the page GZreader draws on is
--- kept, and that page is made the one shown. Once: a later call (the base
--- class reads the layout again after a rotation) changes nothing.
function framebuffer:fbinfoOverride(finfo, vinfo)
    local was = self.was
    if not was or was.yoffset then return end
    was.yoffset = tonumber(vinfo.yoffset)
    was.page_size = tonumber(finfo.line_length) * tonumber(vinfo.yres)
    was.page = self.peek(self.fd, was.page_size)
    if was.yoffset ~= 0 then
        vinfo.yoffset = 0
        vinfo.activate = 0 -- (FB_ACTIVATE_NOW)
        if self.ioctl(self.fd, FBIOPUT_VSCREENINFO, vinfo) ~= 0 then
            logger.warn("nook touch: couldn't show the page GZreader draws on (row", was.yoffset, "stays): the screen may keep the Nook's picture")
        end
    end
end

--- Android's regions: kept (those in use), and all reset.
function framebuffer:takeRegions()
    local kept = {}
    local size = ffi.sizeof("struct gz_omap3epfb_region")
    local r = ffi.new("struct gz_omap3epfb_region")
    for i = 0, REGIONS - 1 do
        ffi.fill(r, size)
        r.index = i
        if self.ioctl(self.fd, GET_REGION, r) == 0 and r.effect ~= 0 then
            local copy = ffi.new("struct gz_omap3epfb_region")
            ffi.copy(copy, r, size)
            kept[#kept + 1] = copy
        end
    end
    -- (a kernel from before regions answers EINVAL: nothing to reset)
    self.ioctl(self.fd, RESET_REGION, ffi.cast("unsigned long", bit.lshift(1, REGIONS) - 1))
    if self.was then self.was.regions = kept end
end

local function update(self, waveform, x, y, w, h)
    x, y, w, h = self.bb:getBoundedRect(x, y, w, h)
    x, y, w, h = self.bb:getPhysicalRect(x, y, w, h)
    if w <= 0 or h <= 0 then return end
    local a = self.area
    a.x0, a.y0, a.x1, a.y1 = x, y, x + w - 1, y + h - 1
    a.wvfid = WVF[waveform] or WVF.gu
    a.threshold = 0 -- (grey, not black and white)
    if self.ioctl(self.fd, REQ_AREA_UPDATE, a) < 0 then
        logger.dbg("nook touch: area update refused", x, y, w, h, waveform)
    end
end

function framebuffer:refreshFullImp(x, y, w, h) update(self, "gc", x, y, w, h) end
function framebuffer:refreshFlashPartialImp(x, y, w, h) update(self, "gc", x, y, w, h) end
function framebuffer:refreshFlashUIImp(x, y, w, h) update(self, "gc", x, y, w, h) end
function framebuffer:refreshPartialImp(x, y, w, h) update(self, "gu", x, y, w, h) end
function framebuffer:refreshUIImp(x, y, w, h) update(self, "gu", x, y, w, h) end
function framebuffer:refreshFastImp(x, y, w, h) update(self, "du", x, y, w, h) end
function framebuffer:refreshA2Imp(x, y, w, h) update(self, "du", x, y, w, h) end

--- The screen back to Android as it left it: its picture on the page
--- GZreader drew on, the page it was showing, that page on the screen (one
--- flashing refresh, while refreshes are still ours), then its regions and
--- settings.
function framebuffer:giveBack()
    local was = self.was
    if not was then return end
    self.was = nil
    local sys = self.sys
    if was.page and self.data then ffi.copy(self.data, was.page, was.page_size) end
    local vinfo = self._vinfo
    if vinfo and was.yoffset and was.yoffset ~= 0 then
        vinfo.yoffset = was.yoffset
        vinfo.activate = 0
        self.ioctl(self.fd, FBIOPUT_VSCREENINFO, vinfo)
    end
    if vinfo and self.area then
        local a = self.area
        a.x0, a.y0, a.x1, a.y1 = 0, 0, vinfo.xres - 1, vinfo.yres - 1
        a.wvfid, a.threshold = WVF.gc, 0
        self.ioctl(self.fd, REQ_AREA_UPDATE, a)
    end
    for _i, r in ipairs(was.regions or {}) do self.ioctl(self.fd, SET_REGION, r) end
    if was.delay then sys.write("epd_delay", was.delay) end
    if was.percent then sys.write("epd_percent", was.percent) end
    sys.write("pgflip_refresh", was.pgflip or 0)
end

function framebuffer:close(reinit)
    -- (reinit: the base class closes and reopens; only a real close gives the screen back)
    if not reinit then self:giveBack() end
    return framebuffer.parent.close(self, reinit)
end

framebuffer.REQ_AREA_UPDATE = REQ_AREA_UPDATE
framebuffer.SET_REGION, framebuffer.GET_REGION, framebuffer.RESET_REGION = SET_REGION, GET_REGION, RESET_REGION
framebuffer.FBIOPUT_VSCREENINFO = FBIOPUT_VSCREENINFO
framebuffer.WVF = WVF
framebuffer.sysWrite, framebuffer.sysRead = sysWrite, sysRead

return require("ffi/framebuffer_linux"):extend(framebuffer)
