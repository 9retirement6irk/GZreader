-- Scribe Colorsoft. The normal MTK refreshFast path sets FORCE_MONOCHROME.
-- WetInkHandler instead uses partial DU with flags clear in stylus mode.
-- Use the same KOReader header and marker counter and a separate zeroed request.
local ffi = require("ffi")
local Live = {}

function Live.supported(screen)
    if not (screen.device and screen.device.model == "KindleScribeColorSoft"
            and screen._gz_colour_refresh == true and screen.refresh_pixel_size == 1
            and screen.waveform_fast == 1 and screen.fd and screen._get_next_marker
            and screen.calculateRealCoordinates and screen.update_data) then return false end
    local ok, valid = pcall(function()
        local type_name = "struct mxcfb_update_data_mtk"
        return ffi.istype(type_name, screen.update_data) and ffi.sizeof(type_name) == 96
            and ffi.offsetof(type_name, "flags") == 32 and ffi.C.MXCFB_SEND_UPDATE_MTK == 0x4060462e
    end)
    return ok and valid
end

local function submit(screen, data)
    return ffi.C.ioctl(screen.fd, ffi.C.MXCFB_SEND_UPDATE_MTK, data)
end

-- Called only after PenMode.enter. Keep rotation and viewport conversion
-- identical to refreshFast. No image hint, full update, inversion or swipe.
function Live.send(screen, list, send)
    if screen.night_mode or not screen:isColorEnabled() then return false end
    local bb = screen.full_bb or screen.bb
    local data = ffi.new("struct mxcfb_update_data_mtk")
    data.temp = ffi.C.TEMP_USE_AMBIENT
    data.waveform_mode = ffi.C.MTK_WAVEFORM_MODE_DU
    data.update_mode = ffi.C.UPDATE_MODE_PARTIAL
    data.hist_bw_waveform_mode = ffi.C.MTK_WAVEFORM_MODE_DU
    data.hist_gray_waveform_mode = ffi.C.MTK_WAVEFORM_MODE_GC16
    send = send or submit
    for _, r in ipairs(list) do
        local x, y, w, h = screen:calculateRealCoordinates(r.x, r.y, r.w, r.h)
        x, y, w, h = bb:getBoundedRect(x, y, w, h, screen.alignment_constraint)
        if w < 1 or h < 1 then return false end
        -- A final one-pixel strip must include a neighbour for a valid update.
        if w == 1 then x, w = math.max(0, x - 1), 2 end
        if h == 1 then y, h = math.max(0, y - 1), 2 end
        x, y, w, h = bb:getPhysicalRect(x, y, w, h)
        if w <= 1 or h <= 1 or w * h >= 6000 then return false end
        if screen.mech_poweron then screen:mech_poweron() end
        local region = data.update_region
        region.left, region.top, region.width, region.height = x, y, w, h
        data.flags = 0
        local previous = screen.marker
        data.update_marker = screen:_get_next_marker()
        if send(screen, data) ~= 0 then
            screen.marker = previous
            return false
        end
    end
    return #list > 0
end

return Live
