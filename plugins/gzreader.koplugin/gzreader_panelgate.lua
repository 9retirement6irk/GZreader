--[[
The quick panel from every full-screen page of GZreader.

The rule (the owner, 2026-12-14): the quick panel is always within reach. A
pull down from the top of the screen opens it, and so does Menu on a Kindle
with keys. Home, the tabs and a book have that from KOReader and ZenOS; a
full-screen page of GZreader's own (a game, a player, a recipe, a preview…)
is the screen's top widget and gets every touch itself, so each one had to
remember to open the panel, and new ones forgot (the games couldn't).

So it's done here, once, for all of them: every widget GZreader shows that
covers the screen (`covers_fullscreen = true`) is given this gate as it's
shown (UIManager.show). The gate looks at a swipe before the page does (a
page that takes every swipe for itself, as a game does, can't keep it), and
at Menu after it (a page with a Menu of its own keeps it).

Left alone: lists (KOReader's Menu: ZenOS opens the panel from those), the
reader and the file manager, the quick panel itself, widgets another program
shows, and a page that says `gz_no_panel = true` with its reason (a page the
panel can't be used over). A page that isn't full-screen but wants the gate
says `gz_panel = true`.
]]

local Gate = {
    ZONE = 0.14,      -- the top of the screen a pull down starts in (ZenOS's own: menu_top_swipe)
    -- (these wrap UIManager.show themselves: the one who called them is who shows the widget)
    WRAPPERS = { "gzreader_panelgate", "gzreader_eink", "gzreader_nook", "gzreader_net", "uimanager" },
    SKIP_NAMES = { ReaderUI = true, FileManager = true, ["gzreader quick panel"] = true },
    DEPTH = 10,       -- callers looked at
    installed = false,
}

local function screenHeight()
    local ok, h = pcall(function() return require("device").screen:getHeight() end)
    return ok and tonumber(h) or 0
end

--- Is `ges` a pull down from the top of a screen `h` high (pure)?
function Gate.fromTop(ges, h)
    if type(ges) ~= "table" or ges.ges ~= "swipe" or ges.direction ~= "south" then return false end
    local y = type(ges.pos) == "table" and tonumber(ges.pos.y)
    return type(y) == "number" and y < (h or 0) * Gate.ZONE
end

--- Is `key` Menu alone (pure)?
function Gate.menuKey(key)
    if type(key) ~= "table" or key.key ~= "Menu" then return false end
    for _name, held in pairs(type(key.modifiers) == "table" and key.modifiers or {}) do
        if held then return false end
    end
    return true
end

--- Is the file `src` (a chunk's name) one of GZreader's own (pure)? nil for one that only passes
--- UIManager.show on, and for what isn't a file.
function Gate.ours(src)
    src = tostring(src or "")
    if src:sub(1, 1) == "=" then return nil end -- (a C function, as pcall: not a file)
    for _i, w in ipairs(Gate.WRAPPERS) do
        if src:find(w, 1, true) then return nil end
    end
    return src:find("gzreader.koplugin", 1, true) ~= nil
end

--- Does `widget`, shown by `shown_by_gzreader`, get the gate (pure)?
function Gate.wants(widget, shown_by_gzreader)
    if type(widget) ~= "table" then return false end
    if widget.gz_no_panel == true then return false end
    if widget.gz_panel == true then return true end
    if widget.covers_fullscreen ~= true or not shown_by_gzreader then return false end
    if Gate.SKIP_NAMES[tostring(widget.name)] then return false end
    -- (a list: ZenOS opens the panel from KOReader's Menu, with its own care for the title bar's keys)
    if widget.item_table ~= nil and type(widget.onMenuSelect) == "function" then return false end
    return true
end

local function plugin()
    local ok, p = pcall(function()
        local RUI = require("apps/reader/readerui").instance
        if RUI and RUI.gzreader then return RUI.gzreader end
        local FM = require("apps/filemanager/filemanager").instance
        return FM and FM.gzreader
    end)
    return ok and p or nil
end

--- The quick panel, over `widget` (`how`: for the log).
function Gate.open(widget, how)
    local p = (type(widget) == "table" and type(widget.plugin) == "table" and widget.plugin.store and widget.plugin) or plugin()
    if not p then return false end
    local ok, Panel = pcall(require, "gzreader_panel")
    if not ok then return false end
    require("gzreader_log").info("panel: opened over", tostring(widget.name or "a full-screen page"), "(" .. how .. ")")
    local okp, err = pcall(Panel.show, p)
    if not okp then require("gzreader_log").warn("panel: couldn't open:", tostring(err)) end
    return okp
end

--- Give `widget` the gate (once): a pull down from the top opens the quick panel before the page
--- sees the swipe; Menu opens it when the page did nothing with the key.
function Gate.guard(widget)
    if rawget(widget, "_gz_gate") then return widget end
    widget._gz_gate = true
    local handle = widget.handleEvent
    if type(handle) ~= "function" then return widget end
    widget.handleEvent = function(self, event)
        if Gate.off then return handle(self, event) end -- (the emulator's survey: how it was without the gate)
        if type(event) == "table" and event.handler == "onGesture" and type(event.args) == "table"
            and Gate.fromTop(event.args[1], screenHeight()) and Gate.open(self, "pulled down") then
            return true
        end
        local done = handle(self, event)
        if not done and type(event) == "table" and event.handler == "onKeyPress" and type(event.args) == "table"
            and Gate.menuKey(event.args[1]) and Gate.open(self, "Menu") then
            return true
        end
        return done
    end
    return widget
end

--- Who is showing a widget: is one of GZreader's own files among the callers of UIManager.show
--- (ZenOS and GZreader wrap it more than once, so the nearest caller says nothing)?
function Gate.shownByUs(level)
    for l = level, level + Gate.DEPTH do
        local info = debug.getinfo(l, "S")
        if not info then return false end
        if Gate.ours(info.source) then return true end
    end
    return false
end

--- Every full-screen page GZreader shows from now on gets the gate.
function Gate.install()
    if Gate.installed then return end
    Gate.installed = true
    local UIManager = require("ui/uimanager")
    local show = UIManager.show
    UIManager.show = function(self, widget, ...)
        if type(widget) == "table" and not rawget(widget, "_gz_gate") then
            local okw, wants = pcall(function()
                local by_us = widget.gz_panel == true or (widget.covers_fullscreen == true and Gate.shownByUs(2))
                return Gate.wants(widget, by_us)
            end)
            if okw and wants then pcall(Gate.guard, widget) end
        end
        return show(self, widget, ...)
    end
end

return Gate
