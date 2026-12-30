-- GZ_EMU_MODEL=scribecs (colour) or scribe (grey). Real toolbar contacts,
-- custom pen and highlighter swatches, preview without committing, persistence.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function step(fn, after) add({ fn = fn, after = after or 2 }) end
local function top() return require("ui/uimanager"):getTopmostVisibleWidget() end
local colour = os.getenv("GZ_EMU_MODEL") == "scribecs"
local ds, chosen
local function button(id)
    for _, b in ipairs(ds.buttons) do
        if b.tool.id == id then
            local r = b.rect
            return { r.x + math.floor(r.w / 2), r.y + math.floor(r.h / 2) }
        end
    end
end
local function tap(id)
    step(function(E) E.penTap(assert(button(id), id)) end)
end
local function wheel()
    local w = top()
    assert(w.name == "gz_colourwheel", "missing wheel: " .. tostring(w.name))
    return w
end
local function action(save)
    step(function(E)
        local w = wheel()
        E.penTap({ w.dimen.x + w.px(save and 260 or 90), w.dimen.y + w.px(486) })
    end)
end
step(function()
    local ui = require("ui/uimanager")
    local fm = require("apps/filemanager/filemanager").instance
    -- Close startup dialogs, including the colour screen's first-run notice.
    for i = #ui._window_stack, 1, -1 do
        local widget = ui._window_stack[i].widget
        if widget.name ~= "home" and widget ~= fm then ui:close(widget) end
    end
    G_reader_settings:saveSetting("color_rendering", colour)
    G_reader_settings:delSetting("gzreader_drawing_recent_inks")
    G_reader_settings:delSetting("gzreader_drawing_color")
    G_reader_settings:delSetting("gzreader_drawing_hl_color")
    G_reader_settings:saveSetting("gzreader_drawing_writing", "pen")
    require("gzreader_drawscreen").show{ title = "Sketchbook", on_done = function() end }
    ds = top()
end, 6)
tap("pen")
if not colour then
    step(function(E)
        assert(ds.flyout == "pen" and not button("custom-colour") and not button("c-blue"))
        E.say("colour checks passed: grey")
    end)
    return s
end
tap("custom-colour")
step(function(E)
    local w = wheel()
    E.penTap({ w.cx - math.floor(w.radius * 0.44), w.cy + math.floor(w.radius * 0.68) })
end)
step(function(E)
    local w = wheel()
    assert(w.v == 1 and w.s > 0.75)
    E.tap({ w.start + math.floor(w.span * 0.72), w.track })
end)
add({ shot = "wheel" })
step(function()
    local w = wheel()
    assert(w.v > 0.70 and w.v < 0.74)
    chosen = require("gzreader_inkcolour").hex(w.h, w.s, w.v)
    assert(not ds.color and #ds.sketch:live() == 0)
end)
action(true)
step(function(E)
    assert(ds.color == chosen and ds.sketch.color == chosen and not ds.flyout and #ds.sketch:live() == 0)
    E.pen({ { 680, 420 }, { 950, 580 }, { 1320, 380 } }, 0.4)
end)
tap("pen")
add({ shot = "swatches" })
step(function()
    assert(ds.sketch:live()[1].color == chosen and button("recent-1"))
    assert(require("gzreader_drawscreen").lastColor() == chosen)
end)
tap("custom-colour")
step(function(E)
    local w = wheel()
    E.pen({ { w.cx, w.cy }, { w.cx + 120, w.cy }, { w.cx + 240, w.cy }, { w.cx + w.radius, w.cy } }, 0.8)
end)
step(function()
    local w = wheel()
    assert(w.s > 0.99 and w.h == 0 and ds.color == chosen)
end)
action(false)
step(function()
    assert(ds.flyout == "pen" and ds.color == chosen)
    assert(#G_reader_settings:readSetting("gzreader_drawing_recent_inks") == 1)
end)
tap("c-blue")
tap("highlighter")
tap("highlighter")
tap("recent-1")
step(function()
    assert(ds.tool == "highlighter" and ds.hl_color == chosen and ds.sketch.hl_color == chosen)
    assert(ds.color == "#1971c2" and #ds.sketch:live() == 1)
end)
tap("highlighter")
tap("custom-colour")
step(function(E)
    local w = wheel()
    E.penTap({ w.dimen.x + w.px(260), w.dimen.y + w.px(30) })
end)
step(function()
    for _, window in ipairs(require("ui/uimanager")._window_stack) do
        local dialog = window.widget
        if dialog.title == "Hex colour" then
            dialog:setInputText("C85BE4")
            for _, row in ipairs(dialog.button_table.buttons_layout) do
                for _, b in ipairs(row) do if b.text == "Set" then return b.callback() end end
            end
        end
    end
    error("Hex input not found")
end)
add({ shot = "highlighter" })
action(true)
step(function(E)
    local screen = require("gzreader_drawscreen")
    assert(ds.hl_color == "#c85be4" and screen.lastHighlight() == ds.hl_color and screen.lastColor() == "#1971c2")
    assert(#G_reader_settings:readSetting("gzreader_drawing_recent_inks") == 2)
    E.say("colour checks passed: pen and highlighter")
end)
return s
