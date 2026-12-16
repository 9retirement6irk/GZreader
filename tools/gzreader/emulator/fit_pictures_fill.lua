-- Fit pictures → Fill: a picture book (GZ_EMU_BOOK, pages narrower than the
-- screen) fitted in its own shape (On), stretched to the whole screen (Fill),
-- back to On, then Fill from Settings' default (the book with no choice of
-- its own). Writes <out>/fit_fill.txt (the choice at each step) and shots
-- fill-*: with On the page has white at its sides, with Fill it has none.
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function note(...) local t = {} for i = 1, select("#", ...) do t[#t + 1] = tostring(select(i, ...)) end lines[#lines + 1] = table.concat(t, " ") end
local function UIM() return require("ui/uimanager") end
local function R() return require("apps/reader/readerui").instance end
local function PB() return require("gzreader_picturebook") end
local function state(tag)
    return { fn = function()
        local ds = R().doc_settings
        note(tag, "choice", PB().choice(R()), "fitted", tostring(PB().isOn(R())), "filled", tostring(PB().isFilled(R())),
            "own", tostring(ds:readSetting("gzreader_pb_fill_screen")), "default", tostring(PB().fillDefault()),
            "plan", PB().fillText(ds:readSetting("gzreader_pb_fill_plan")), "pages", R().document:getPageCount())
    end, after = 1 }
end
local function page2() return { fn = function() R():handleEvent(require("ui/event"):new("GotoPage", 2)) end, after = 4 } end

add({ fn = function()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
end, after = 6 })
add({ fn = function()
    os.execute("mkdir -p /mnt/us/GZreader && cp " .. (os.getenv("GZ_EMU_BOOK") or "book.epub") .. " /mnt/us/GZreader/fill.epub")
    require("apps/reader/readerui"):showReader("/mnt/us/GZreader/fill.epub")
end, after = 45 })
add(page2())
add(state("opened (fitted by itself):"))
add({ shot = "fill-1-on" })
add({ fn = function() PB().choose(R(), 3) end, after = 25 })
add(page2())
add(state("Fill chosen:"))
add({ shot = "fill-2-fill" })
add({ fn = function() PB().choose(R(), 2) end, after = 25 })
add(page2())
add(state("On chosen:"))
add({ shot = "fill-3-on-again" })
add({ fn = function()
    -- (as a book you never chose for) Settings → Reader → Appearance → Picture books fill the screen
    R().doc_settings:delSetting("gzreader_pb_fill_screen")
    PB().settingsItem().callback()
end, after = 25 })
add(page2())
add(state("the default turned on:"))
add({ shot = "fill-4-default" })
add({ fn = function() PB().choose(R(), 1) end, after = 25 })
add(page2())
add(state("Off chosen:"))
add({ shot = "fill-5-off" })
add({ fn = function(E)
    G_reader_settings:delSetting("gzreader_pb_fill_default")
    local f = io.open(E.out .. "/fit_fill.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
