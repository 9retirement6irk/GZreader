-- Where measuring one note (Notes.paperHeight, as the columns do) spends its
-- time: a long note and a short one, each measured 20 times with nothing kept.
-- With demo/mock_memos.py --sample --many 150 on 127.0.0.1:18090; a touch
-- model (GZ_EMU_MODEL=scribe). Writes <out>/notes-measure.txt.
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function Notes() return require("gzreader_notes") end
local T = {}
local function wrap(mod, name, key)
    local orig = mod[name]
    mod[name] = function(...)
        local t0 = os.clock()
        local r = { orig(...) }
        T[key] = (T[key] or 0) + os.clock() - t0
        T[key .. "_n"] = (T[key .. "_n"] or 0) + 1
        return unpack(r)
    end
end
add({ fn = function()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
end, after = 6 })
add({ fn = function(E)
    E.say("connect ->", tostring(Notes().connect(plugin(), "127.0.0.1:18090", "memos-test-token")))
    if Notes().connect_menu then UIM():close(Notes().connect_menu, "full"); Notes().connect_menu = nil end
    Notes().show(plugin())
end, after = 60 })
add({ fn = function()
    local N, Sticky = Notes(), require("gzreader_sticky")
    local b = N.board
    local a = b and b._gz_ahead
    if not (a and a.cell_w) then lines[#lines + 1] = "no board in columns"; return end
    local long, short
    for _i, e in ipairs(b.item_table) do
        local c = e.memo and e.memo.content or ""
        if #c > 1500 and not long then long = e.memo end
        if #c < 200 and #c > 20 and not short and not (e.memo.attachments and #e.memo.attachments > 0) then short = e.memo end
    end
    for _k, memo in ipairs({ long, short }) do
        local probe = { menu = b, look = Sticky.look(1), full_h = a.full, dimen = { w = a.cell_w, h = a.full }, measure = true }
        local ok, err = pcall(N._StickyItem.compactNote, probe, memo, a.cell_w, a.full)
        lines[#lines + 1] = "a measure: " .. (ok and "ok" or ("failed: " .. tostring(err)))
        probe.measure = nil
        ok, err = pcall(N._StickyItem.compactNote, probe, memo, a.cell_w, a.full)
        lines[#lines + 1] = "a card as drawn: " .. (ok and "ok" or ("failed: " .. tostring(err)))
        -- timed: built for measuring, built as drawn, and paperHeight with nothing kept (a new width each time)
        local function timed(fn)
            local c0 = os.clock()
            for r = 1, 10 do fn(r) end
            return (os.clock() - c0) * 100
        end
        local tm = timed(function() probe.measure = true; local f = select(2, pcall(N._StickyItem.compactNote, probe, memo, a.cell_w, a.full)); if f and f.free then f:free() end end)
        local td = timed(function() probe.measure = nil; local f = select(2, pcall(N._StickyItem.compactNote, probe, memo, a.cell_w, a.full)); if f and f.free then f:free() end end)
        local tp = timed(function(r) N.paperHeight(b, memo, a.cell_w + r, a.full) end)
        lines[#lines + 1] = string.format("%d characters: built for measuring %.1f ms, built as drawn %.1f ms, paperHeight (nothing kept) %.1f ms", #(memo.content or ""), tm, td, tp)
    end
    -- every note on the board: measured (paperHeight's way) as tall as drawn?
    local same, differ, shown = 0, 0, {}
    for i, e in ipairs(b.item_table) do
        if e.memo then
            local pm = { menu = b, look = Sticky.look(1), full_h = a.full, dimen = { w = a.cell_w, h = a.full }, measure = true }
            local pd = { menu = b, look = Sticky.look(1), full_h = a.full, dimen = { w = a.cell_w, h = a.full } }
            local ok1, f1, _, h1 = pcall(N._StickyItem.compactNote, pm, e.memo, a.cell_w, a.full)
            local ok2, f2, _, h2 = pcall(N._StickyItem.compactNote, pd, e.memo, a.cell_w, a.full)
            if ok1 and f1 and f1.free then f1:free() end
            if ok2 and f2 and f2.free then f2:free() end
            local att = N.pictureAttachments(e.memo)[1]
            if att then
                local path = require("gzreader_memos").filePath(att)
                lines[#lines + 1] = string.format("note %d: %s, its file %s; measured %s, drawn %s", i, N.isDrawing(att) and "a drawing" or "a picture",
                    require("libs/libkoreader-lfs").attributes(path, "mode") == "file" and "here" or "not here", tostring(h1), tostring(h2))
            end
            if ok1 and ok2 and h1 == h2 then same = same + 1 else
                differ = differ + 1
                if #shown < 5 then shown[#shown + 1] = string.format("note %d (%d characters, %d attachments): %s vs %s", i, #(e.memo.content or ""),
                    #(e.memo.attachments or {}), tostring(ok1 and h1 or f1), tostring(ok2 and h2 or f2)) end
            end
        end
    end
    lines[#lines + 1] = string.format("measured as tall as drawn: %d notes; different: %d %s", same, differ, table.concat(shown, "; "))
    -- the same pixels: a long note's card from its start and from all its words; the tilt copied and blended
    local Blitbuffer, ffi = require("ffi/blitbuffer"), require("ffi")
    local bit = require("bit")
    local function plain(src, deg) -- (the whole-number blend of every pixel, nothing copied: Sticky.rotate before)
        local rad = math.rad(deg)
        local ca, sa = math.cos(rad), math.sin(rad)
        local sw, sh = src:getWidth(), src:getHeight()
        local dw = math.ceil(math.abs(sw * ca) + math.abs(sh * sa))
        local dh = math.ceil(math.abs(sw * sa) + math.abs(sh * ca))
        local rgb = src:getType() == Blitbuffer.TYPE_BBRGB32
        local bpp = rgb and 4 or 1
        local dst = Blitbuffer.new(dw, dh, rgb and Blitbuffer.TYPE_BBRGB32 or Blitbuffer.TYPE_BB8)
        local sp, ss = ffi.cast("uint8_t*", src.data), tonumber(src.stride)
        local dp, ds = ffi.cast("uint8_t*", dst.data), tonumber(dst.stride)
        local ONE = 65536
        local dfx, dfy = math.floor(ca * ONE + 0.5), math.floor(-sa * ONE + 0.5)
        for y = 0, dh - 1 do
            local ry = y - dh / 2
            local fx = math.floor((sa * ry - ca * dw / 2 + sw / 2) * ONE + 0.5)
            local fy = math.floor((ca * ry + sa * dw / 2 + sh / 2) * ONE + 0.5)
            for x = 0, dw - 1 do
                for c = 0, bpp - 1 do
                    local level = 255
                    if fx >= 0 and fy >= 0 and fx <= (sw - 1) * ONE - 1 and fy <= (sh - 1) * ONE - 1 then
                        local i = bit.rshift(fy, 16) * ss + bit.rshift(fx, 16) * bpp + c
                        local tx, ty = bit.rshift(bit.band(fx, 0xffff), 8), bit.rshift(bit.band(fy, 0xffff), 8)
                        local top = sp[i] * 256 + (sp[i + bpp] - sp[i]) * tx
                        local bot = sp[i + ss] * 256 + (sp[i + ss + bpp] - sp[i + ss]) * tx
                        level = bit.rshift(top * 256 + (bot - top) * ty + 32768, 16)
                    end
                    dp[y * ds + x * bpp + c] = level
                end
                fx, fy = fx + dfx, fy + dfy
            end
        end
        return dst
    end
    local function unlike(b1, b2)
        if b1:getWidth() ~= b2:getWidth() or b1:getHeight() ~= b2:getHeight() then return -1 end
        local p1, p2 = ffi.cast("uint8_t*", b1.data), ffi.cast("uint8_t*", b2.data)
        local n = 0
        for k = 0, tonumber(b1.stride) * b1:getHeight() - 1 do if p1[k] ~= p2[k] then n = n + 1 end end
        return n
    end
    local Colour = require("gzreader_colour")
    local real_enabled = Colour.enabled
    for _c, colour in ipairs({ false, true }) do
        Colour.enabled = function() return colour end
        local cards, card_diff, tilts, tilt_diff = 0, 0, 0, 0
        for i, e in ipairs(b.item_table) do
            if e.memo and #(e.memo.content or "") > 1500 and cards < 8 then
                local function card(start)
                    local keep = N.LONG_START
                    N.LONG_START = start
                    local look = Sticky.look(i)
                    local pd = { menu = b, look = look, full_h = a.full, dimen = { w = a.cell_w, h = a.full } }
                    local f, nw, nh = N._StickyItem.compactNote(pd, e.memo, a.cell_w, a.full)
                    N.LONG_START = keep
                    local img = Sticky.image(f, nw, nh, look, false)
                    f:free()
                    return img
                end
                local img1, img2 = card(800), card(1e9)
                cards = cards + 1
                if unlike(img1, img2) ~= 0 then card_diff = card_diff + 1 end
                img1:free(); img2:free()
                -- the tilt: a card's canvas turned both ways
                local f, nw, nh = N._StickyItem.compactNote({ menu = b, look = Sticky.look(i), full_h = a.full, dimen = { w = a.cell_w, h = a.full } },
                    e.memo, a.cell_w, a.full)
                local canvas = Blitbuffer.new(nw + 20, nh + 20, colour and Blitbuffer.TYPE_BBRGB32 or Blitbuffer.TYPE_BB8)
                canvas:fill(Blitbuffer.COLOR_WHITE)
                canvas:paintRect(14, 15, nw, nh, Blitbuffer.gray(0.30))
                f:paintTo(canvas, 10, 10)
                f:free()
                for _d, deg in ipairs({ -2.4, 1.9, 0.7 }) do
                    local r1, r2 = Sticky.rotate(canvas, deg), plain(canvas, deg)
                    tilts = tilts + 1
                    if unlike(r1, r2) ~= 0 then tilt_diff = tilt_diff + 1 end
                    r1:free(); r2:free()
                end
                canvas:free()
            end
        end
        lines[#lines + 1] = string.format("%s: %d long notes' cards from their start, %d different from all their words; %d tilts, %d different from the plain blend",
            colour and "colour" or "grey", cards, card_diff, tilts, tilt_diff)
    end
    Colour.enabled = real_enabled
    wrap(Sticky, "preview", "preview")
    wrap(N, "deckOf", "deckOf")
    wrap(N, "pictureAttachments", "attachments")
    wrap(N, "heightKey", "key")
    wrap(N, "headingAndRest", "heading")
    local TB = require("ui/widget/textboxwidget")
    wrap(TB, "init", "textbox")
    local TW = require("ui/widget/textwidget")
    wrap(TW, "init", "textwidget")
    wrap(require("ui/font"), "getFace", "face")
    for _k, case in ipairs({ { "long", long }, { "short", short } }) do
        local memo = case[2]
        if memo then
            for k in pairs(T) do T[k] = 0 end
            local c0 = os.clock()
            for _r = 1, 20 do
                N.heights = {}
                N.paperHeight(b, memo, a.cell_w, a.full)
            end
            local all = (os.clock() - c0) * 1000 / 20
            local parts = {}
            for _j, k in ipairs({ "preview", "deckOf", "attachments", "key", "heading", "textbox", "textwidget", "face" }) do
                parts[#parts + 1] = string.format("%s %.1f ms (%d)", k, (T[k] or 0) * 1000 / 20, (T[k .. "_n"] or 0) / 20)
            end
            lines[#lines + 1] = string.format("%s note (%d characters): %.1f ms a measure | %s", case[1], #(memo.content or ""), all, table.concat(parts, " | "))
        end
    end
end, after = 2 })
add({ fn = function(E)
    local f = io.open(E.out .. "/notes-measure.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
    for _i, l in ipairs(lines) do E.say("measure", l) end
end, after = 0.5 })
return s
