-- Done on a planner opened straight from the Notes board, on a colour screen: the Scribe Colorsoft's crash of
-- 2026-12-14 and 2026-12-21 ("Saving planner pdf crashes gzreader"). Saving the writing let go of every note image
-- the board keeps while the board, still open under the drawing screen, went on showing them; the screen drawn again
-- then read freed memory (a colour note's image is over a megabyte: unmapped when freed), a segmentation fault.
--   python3 -I demo/mock_memos.py 18090 --sample --drawings &
--   GZ_EMU_MODEL=scribe GZ_EMU_TREE=<tree>/koreader run.sh planner_done.lua <out>
-- Checks in <out>/planner-done-checks.txt (before the fix GZreader ends at Done: no file, and "let go while the
-- board showed them" in the run's log).
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(E, ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what; E.say("check", lines[#lines]) end
local function UIM() return require("ui/uimanager") end
local function plugin() local fm = require("apps/filemanager/filemanager").instance; return fm and fm.gzreader end
local function screen()
    for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == "gz_drawscreen" then return w.widget end end
end
local memo

-- three pages, a few words on each
local function writePdf(path)
    local function page(text) return "BT /F1 40 Tf 72 700 Td (" .. text .. ") Tj ET 72 200 468 400 re S" end
    local c1, c2, c3 = page("Monday"), page("Tuesday"), page("Wednesday")
    local objs = {
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R 5 0 R 7 0 R] /Count 3 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 9 0 R >> >> >>",
        "<< /Length " .. #c1 .. " >>\nstream\n" .. c1 .. "\nendstream",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 6 0 R /Resources << /Font << /F1 9 0 R >> >> >>",
        "<< /Length " .. #c2 .. " >>\nstream\n" .. c2 .. "\nendstream",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 8 0 R /Resources << /Font << /F1 9 0 R >> >> >>",
        "<< /Length " .. #c3 .. " >>\nstream\n" .. c3 .. "\nendstream",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    }
    local out, offs = { "%PDF-1.4\n" }, {}
    local len = #out[1]
    for i, o in ipairs(objs) do
        offs[i] = len
        local chunk = i .. " 0 obj\n" .. o .. "\nendobj\n"
        out[#out + 1] = chunk
        len = len + #chunk
    end
    local xref = { "xref\n0 " .. (#objs + 1) .. "\n0000000000 65535 f \n" }
    for _i, o in ipairs(offs) do xref[#xref + 1] = string.format("%010d 00000 n \n", o) end
    out[#out + 1] = table.concat(xref)
    out[#out + 1] = "trailer\n<< /Size " .. (#objs + 1) .. " /Root 1 0 R >>\nstartxref\n" .. len .. "\n%%EOF\n"
    local f = io.open(path, "wb")
    f:write(table.concat(out))
    f:close()
end

add({ fn = function(E)
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    -- a colour screen, as the Scribe Colorsoft's (this panel is grey: the notes' images are still made in colour)
    local Screen = require("device").screen
    Screen.isColorEnabled = function() return true end
    local p = plugin()
    p.store.memos = { server = "http://127.0.0.1:18090", token = "memos-test-token", prefix = "/api/v1", user = "Will" }
    local Memos = require("gzreader_memos")
    local c = Memos:new(p.store.memos)
    local path = E.out .. "/planner.pdf"
    writePdf(path)
    memo = c:create("# Weekly planner\n\n#planner", "PRIVATE")
    local att = memo and c:uploadAttachment(path, "Weekly planner.pdf", memo.name, "application/pdf")
    check(E, memo and att, "a planner note in Memos (only a PDF)")
    require("gzreader_notes").show(p)
end, after = 9 })
add({ shot = "pd-1-board" })
add({ fn = function(E)
    local Notes = require("gzreader_notes")
    local m
    for _i, n in ipairs(Notes.notes or {}) do if memo and n.name == memo.name then m = n end end
    E.memo = m
    local n, bytes, kind = 0, 0, "?"
    for _k, kept in pairs(Notes.images) do
        if kept.gen == Notes.image_gen then
            n = n + 1
            kind = kept.bb:getType()
            bytes = math.max(bytes, kept.bb:getWidth() * kept.bb:getHeight() * (kept.bb:getBpp() / 8))
        end
    end
    check(E, m ~= nil and n > 0 and require("gzreader_colour").enabled(),
        "the board shows its notes from kept images, in colour (" .. n .. " of them, the biggest " .. math.floor(bytes / 1024) .. " KB, type " .. tostring(kind) .. ")")
    -- the planner, opened from the board as a tap on it does: on its pages, the board still under it
    if m then Notes.showNote(plugin(), m) end
end, after = 5 })
add({ shot = "pd-2-planner" })
add({ fn = function(E)
    local d = screen()
    check(E, d ~= nil and #d.pages == 3 and require("gzreader_notes").board ~= nil, "the planner opened on its 3 pages; the board is still open under it")
    if d then
        local c = d.canvas
        local x, y, w = c.x + (d.ox or 0) + math.floor(c.w * 0.2), c.y + (d.oy or 0) + math.floor(c.h * 0.55), math.floor(c.w * 0.6)
        local pts = {}
        for i = 0, 10 do pts[#pts + 1] = { x + math.floor(w * 0.1 * i), y + math.floor(25 * math.sin(i)) } end
        E.pen(pts, 0.5)
        E.penAway(0.6)
    end
end, after = 3 })
add({ shot = "pd-3-written" })
add({ fn = function(E)
    local Notes = require("gzreader_notes")
    local d = screen()
    local board = Notes.board
    -- the images the board is showing now, and whether it's drawn again before any is let go
    local shown = {}
    for _k, kept in pairs(Notes.images) do if kept.gen == Notes.image_gen then shown[#shown + 1] = kept.bb end end
    local function gone()
        local n = 0
        for _i, bb in ipairs(shown) do if bb:getAllocated() == 0 then n = n + 1 end end
        return n
    end
    local draws, gone_before_draw = 0, 0
    local real = board.updateItems
    board.updateItems = function(...)
        if draws == 0 then gone_before_draw = gone() end
        draws = draws + 1
        return real(...)
    end
    check(E, d ~= nil and d.sketch and not d.sketch:isEmpty() and #shown > 0, "a line written on page 1 (" .. #shown .. " note images on the board under it)")
    if d then d:done() end
    board.updateItems = real
    local after = gone()
    E.say("after Done:", after, "of", #shown, "of the board's images let go;", draws, "draw(s) of the board;", gone_before_draw, "let go before it was drawn again")
    check(E, gone_before_draw == 0 and (after == 0 or draws > 0),
        "Done: no note image let go while the board showed it (" .. after .. " let go, the board drawn again " .. draws .. " time(s) first)")
    check(E, draws > 0 and Notes.board == board, "…and the board is drawn again at once, with what was written")
end, after = 4 })
add({ shot = "pd-4-after-done" })
add({ fn = function(E)
    local Notes = require("gzreader_notes")
    local m = E.memo
    local written = 0
    for _i, a in ipairs(m and m.attachments or {}) do if not tostring(a.type):match("pdf") then written = written + 1 end end
    check(E, screen() == nil and Notes.board ~= nil and written == 1, "back on the board, GZreader still running; the page written on is the note's (" .. written .. ")")
    check(E, #(Notes.retired or {}) == 0, "nothing left set aside (" .. #(Notes.retired or {}) .. ")")
    local f = io.open(E.out .. "/planner-done-checks.txt", "w")
    f:write(table.concat(lines, "\n") .. "\n")
    f:close()
end, after = 1 })
return s
