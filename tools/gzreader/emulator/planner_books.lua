-- The planner books (gzreader_planner.lua) as KOReader's own MuPDF reads them
-- (any model; GZ_EMU_MODEL=scribe is the size they're made for): each book made
-- in colour, opened, its pages counted, its links read (to pages and where they
-- land), a few pages rendered (planner-<book>-<page>.png), and the Paper
-- window's Planners tab with the books (planner-window.png, a colour canvas).
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
add({ fn = function()
    local st = UIM()._window_stack
    for i = #st, 1, -1 do
        local w = st[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
end, after = 6 })
add({ fn = function(E)
    local Planner = require("gzreader_planner")
    local PdfMarkup = require("gzreader_pdfmarkup")
    local function check(ok, msg) E.say((ok and "ok   " or "FAIL ") .. msg) end
    local books = {
        { "year", 2027, { 1, 2, 15 }, { [1] = { 2, 13 }, [2] = { 1, 14 } } },
        { "daily", { year = 2026, month = 12 }, { 1, 2 }, { [1] = { 2, 32 } } },
        { "focus", { year = 2026, month = 12 }, { 1, 2, 33, 38, 39, 41 }, { [2] = { 1, 33, 39, 41 }, [1] = { 2, 32 } } },
        { "goals", { year = 2026, month = 12 }, { 1, 2 }, { [1] = { 1, 6 } } },
        { "budget", 2027, { 1, 2, 14 }, { [1] = { 2, 13, 14 } } },
    }
    for _i, b in ipairs(books) do
        local id, arg, shots, wanted = b[1], b[2], b[3], b[4]
        local doc, title, pages = Planner.make(id, arg)
        local path = E.out .. "/planner-" .. id .. ".pdf"
        local ok, size = doc:write(path)
        local pdf = PdfMarkup.open(path)
        check(ok and pdf and pdf.count == pages, string.format("%s (%s): %d pages, %d bytes, MuPDF reads %s", id, title, pages, size or 0, pdf and pdf.count or "nothing"))
        if pdf then
            -- the links: every one to a page of the PDF, and the ones each page should have
            local all_ok, count = true, 0
            for n = 1, pdf.count do
                for _k, l in ipairs(pdf.links(n, nil)) do
                    count = count + 1
                    if l.target.kind ~= "page" or l.target.page < 1 or l.target.page > pdf.count then all_ok = false end
                end
            end
            check(all_ok and count > pages, string.format("%s: %d links, each to one of its pages", id, count))
            for n, targets in pairs(wanted) do
                local have = {}
                for _k, l in ipairs(pdf.links(n, nil)) do have[l.target.page] = true end
                local missing = {}
                for _k, t in ipairs(targets) do if not have[t] then missing[#missing + 1] = t end end
                check(#missing == 0, string.format("%s: page %d links to %s %s", id, n, table.concat(targets, ", "),
                    #missing > 0 and ("(missing " .. table.concat(missing, ", ") .. ")") or ""))
            end
            for _k, n in ipairs(shots) do pdf.render(n, E.out .. "/planner-" .. id .. "-" .. n .. ".png", 1240) end
            pdf.close()
        end
    end
end, after = 4 })
add({ fn = function(E)
    local Screen = require("device").screen
    local Blitbuffer = require("ffi/blitbuffer")
    local real = Screen.isColorEnabled
    Screen.isColorEnabled = function() return true end
    local Pages = require("gzreader_drawpages")
    local list = Pages.showPapers{ current = "weekly", create = true, on_pick = function() end, on_back = function() end }
    list:setGroup("Books")
    local out = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
    out:fill(Blitbuffer.COLOR_WHITE)
    list:paintTo(out, 0, 0)
    out:writePNG(E.out .. "/planner-window.png")
    -- the single pages: Planning in Planners, the Money tab
    for _k, shot in ipairs({ { "plan", "Day", "planner-window-day.png" }, { "plan", "Month", "planner-window-month.png" }, { "paper", "Templates", "planner-window-templates.png" }, { "health", nil, "planner-window-health.png" }, { "paper", nil, "planner-window-paper.png" }, { "money", nil, "planner-window-money.png" } }) do
        list:setTab(shot[1])
        if shot[2] then list:setGroup(shot[2]) end
        out:fill(Blitbuffer.COLOR_WHITE)
        list:paintTo(out, 0, 0)
        out:writePNG(E.out .. "/" .. shot[3])
    end
    out:free()
    local n = 0
    for _i, g in ipairs(list.tabs[2].groups) do if g.label == "Books" then n = #g.items end end
    E.say((n == 6 and "ok   " or "FAIL ") .. "the Planners tab of a new drawing's window: " .. n .. " books (the bullet journal among them)")
    -- Recent: the papers chosen last, first in the Paper tab
    for _k, id in ipairs({ "graph", "tpl:net-worth", "tpl:moon-month", "cornell" }) do require("gzreader_notepaper").used(id) end
    list.tabs = nil
    list:setTab("paper")
    local out2 = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
    out2:fill(Blitbuffer.COLOR_WHITE)
    list:paintTo(out2, 0, 0)
    out2:writePNG(E.out .. "/planner-window-recent.png")
    out2:free()
    E.say(((list.tabs[1].groups[1].label == "Recent" and #list.tabs[1].groups[1].items == 4) and "ok   " or "FAIL ")
        .. "Recent first in the Paper tab: the papers chosen last")
    G_reader_settings:delSetting("gzreader_paper_recent")
    UIM():close(list)
    local page = Pages.showPapers{ current = "weekly", window = true, on_pick = function() end, on_back = function() end }
    local m = 0
    for _i, g in ipairs(page.tabs[2].groups) do if g.label == "Books" then m = #g.items end end
    E.say((m == 0 and "ok   " or "FAIL ") .. "…a page's paper (not a new drawing): no planner books")
    UIM():close(page)
    Screen.isColorEnabled = real
    -- a single page as a page's paper: drawn once as a picture, a drawing page's background
    local Notepaper = require("gzreader_notepaper")
    for _k, id in ipairs({ "tpl:moon-month", "tpl:priority-matrix" }) do
        local item = Notepaper.get(id)
        local path = item and Notepaper.path(item)
        local scene = path and Notepaper.scene(id)
        local el = scene and scene.elements[1]
        E.say(((el and el.locked and el.width == item.w and Notepaper.idOf(scene, el) == id) and "ok   " or "FAIL ")
            .. id .. " as paper: " .. tostring(path) .. " " .. tostring(item and item.w) .. "x" .. tostring(item and item.h))
        if path then os.execute("cp '" .. path .. "' '" .. E.out .. "/paper-" .. id:sub(5) .. ".png'") end
    end
end, after = 4 })
return s
