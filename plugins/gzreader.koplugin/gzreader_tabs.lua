--[[--
What GZreader's own tabs in ZenOS's tab bar (Catalog, Notes, Calendar, House, Recipes…)
share: closing each other when one opens, and ZenOS's status row (clock,
Wi-Fi, battery) as their title.
]]

local UIManager = require("ui/uimanager")

local Tabs = {
    IDS = { ct_grimmory = true, ct_notes = true, ct_calendar = true, ct_music = true, ct_audiobooks = true, ct_house = true, ct_recipes = true,
        ct_podcasts = true, ct_games = true, ct_paper = true },
}

-- The game board's and the daily paper's tabs: their pages drawn inside a tab view (Tabs.host), under ZenOS's status
-- row and over the tab bar, with no close button.
Tabs.GAMES_ID, Tabs.PAPER_ID = "ct_games", "ct_paper"

--- GZreader's tabs that any device may add, as ZenOS's tab list has them (config/defaults.lua has the same): the
--- game board, the daily paper, and Podcasts where sound can be played. (The owner asked for these three to be there
--- to add, 2026-12-16.)
function Tabs.offered()
    local out = {
        { id = Tabs.GAMES_ID, type = "action", action = { gzreader_games = true }, label = "Games", icon = "tab_games" },
        { id = Tabs.PAPER_ID, type = "action", action = { gzreader_paper = true }, label = "Paper", icon = "tab_news" },
    }
    local ok, can = pcall(function() return require("gzreader_podcasts").available() end)
    if ok and can then out[#out + 1] = require("gzreader_podcasts").tabEntry() end
    return out
end

--- Close GZreader's other tab views. ZenOS opens an action tab on top of the
--- one that's open, so switching between them stacked full-screen views.
function Tabs.closeOthers(keep_id)
    local close = {}
    for _i, w in ipairs(UIManager._window_stack or {}) do
        local id = w.widget and w.widget._gz_navbar_tab_id
        if id and id ~= keep_id and Tabs.IDS[id] then close[#close + 1] = w.widget end
    end
    for _i, widget in ipairs(close) do UIManager:close(widget) end
end

--- ZenOS (its plugin object), or nil. __ZEN_UI_PLUGIN is only set while ZenOS
--- sets itself up; after that the file manager has it.
function Tabs.zen()
    local FileManager = require("apps/filemanager/filemanager")
    return (FileManager.instance and FileManager.instance.zenos) or rawget(_G, "__ZEN_UI_PLUGIN")
end

---------------------------------------------------------------- over a book

--- The name a tab's view has while it's opened over a book (a tile of the quick
--- panel's while reading): ZenOS makes no room for the tab bar for a view with
--- a name, and adds none to a view without a tab id when it's made.
Tabs.OVER_NAME = "gz_tab_over_book"

--- Is a book open (the tab's view goes over it, full screen, without the tab bar)?
function Tabs.overBook()
    local rd = package.loaded["apps/reader/readerui"]
    local ui = type(rd) == "table" and rd.instance
    return type(ui) == "table" and ui.document ~= nil
end

--- A tab view's `name` and `_gz_navbar_tab_id` as it's made: none and the
--- tab's id at Home; over a book, Tabs.OVER_NAME and none (set the id on the
--- view once it's made: GZreader's tabs close each other by it).
function Tabs.frame(id)
    if Tabs.overBook() then return Tabs.OVER_NAME, nil end
    return nil, id
end

---------------------------------------------------------------- on or off

Tabs.MAX_SHOWN = 7 -- (ZenOS's tab bar)

local function navbar()
    local zen = Tabs.zen()
    local nb = zen and type(zen.config) == "table" and zen.config.navbar
    if type(nb) ~= "table" then return nil end
    return nb, zen
end

--- Whether tab `id` is in the tab bar.
function Tabs.shown(id)
    local nb = navbar()
    return nb ~= nil and type(nb.show_tabs) == "table" and nb.show_tabs[id] == true
end

--- Put tab `id` in the tab bar, or take it out (as Settings → Home and tabs →
--- Tab bar → Tabs does). `entry`: its definition, added to ZenOS's tab list
--- when it isn't there. False when it can't: no ZenOS, or 7 tabs already
--- (then `full(message)` is called with what to do).
function Tabs.setShown(id, on, entry, full)
    local nb, zen = navbar()
    if not nb then return false end
    nb.show_tabs = type(nb.show_tabs) == "table" and nb.show_tabs or {}
    nb.tab_order = type(nb.tab_order) == "table" and nb.tab_order or {}
    nb.custom_tabs = type(nb.custom_tabs) == "table" and nb.custom_tabs or {}
    local has_tab, listed = false, false
    for _i, t in ipairs(nb.custom_tabs) do if type(t) == "table" and t.id == id then has_tab = true end end
    if not has_tab and entry then table.insert(nb.custom_tabs, entry) end
    for _i, t in ipairs(nb.tab_order) do if t == id then listed = true end end
    if not listed then table.insert(nb.tab_order, id) end
    if on and nb.show_tabs[id] ~= true then
        local count = 0
        for _i, t in ipairs(nb.tab_order) do if nb.show_tabs[t] == true then count = count + 1 end end
        if count >= Tabs.MAX_SHOWN then
            local _ = require("gettext")
            if full then full(_("The tab bar has 7 tabs already: turn one off first (Settings → Home and tabs → Tab bar → Tabs).")) end
            return false
        end
    end
    nb.show_tabs[id] = on and true or false
    if type(zen.saveConfig) == "function" then pcall(zen.saveConfig, zen) end
    local reinject = rawget(_G, "__ZEN_UI_REINJECT_NAVBARS") or rawget(_G, "__ZEN_UI_REINJECT_FM_NAVBAR")
    if type(reinject) == "function" then UIManager:scheduleIn(0, reinject) end
    require("gzreader_log").info("tabs:", id, on and "shown" or "hidden")
    return true
end

--- List `entries` (Tabs.offered) in a tab bar's settings `nb` (ZenOS's config.navbar) when they aren't: each known to
--- the tab list and in its order, off until turned on. A tab that's there already is left as it is (on or off, where
--- it stands). Pure. Returns how many were added.
function Tabs.listIn(nb, entries)
    if type(nb) ~= "table" then return 0 end
    nb.show_tabs = type(nb.show_tabs) == "table" and nb.show_tabs or {}
    nb.tab_order = type(nb.tab_order) == "table" and nb.tab_order or {}
    nb.custom_tabs = type(nb.custom_tabs) == "table" and nb.custom_tabs or {}
    local added = 0
    for _i, entry in ipairs(entries or {}) do
        local known, listed = false, false
        for _j, t in ipairs(nb.custom_tabs) do if type(t) == "table" and t.id == entry.id then known = true end end
        for _j, t in ipairs(nb.tab_order) do if t == entry.id then listed = true end end
        if not known then table.insert(nb.custom_tabs, entry) end
        if not listed then table.insert(nb.tab_order, entry.id) end
        if nb.show_tabs[entry.id] == nil then nb.show_tabs[entry.id] = false end
        if not (known and listed) then added = added + 1 end
    end
    return added
end

--- Make sure the tabs any device may add are in Settings → Home and tabs → Tab bar → Tabs (a tab bar set up before
--- a tab existed doesn't list it). Run once GZreader and ZenOS are both up. Returns how many were added.
function Tabs.offer()
    local nb, zen = navbar()
    if not nb then return 0 end
    local added = Tabs.listIn(nb, Tabs.offered())
    if added > 0 then
        if type(zen.saveConfig) == "function" then pcall(zen.saveConfig, zen) end
        require("gzreader_log").info("tabs: listed", added, "more to add")
    end
    return added
end

--- ZenOS's status row in a tab view's title, with `label`; no close button.
function Tabs.decorate(menu, label)
    local zen = Tabs.zen()
    if not (menu and menu.title_bar and zen) then return end
    local SharedState = require("common/shared_state")
    local createStatusRow = SharedState.get(zen, "createStatusRow")
    if type(createStatusRow) ~= "function" then return end
    require("modules/filebrowser/patches/standalone_page").apply_status_row(menu, {
        createStatusRow = createStatusRow,
        createStatusRowCustomBack = SharedState.get(zen, "createStatusRowCustomBack"),
        repaintTitleBar = SharedState.get(zen, "repaintTitleBar"),
        label = label,
    })
    -- touch Kindles: the buttons in place of the key hints (a new title bar loses them)
    if menu._gz_actions then pcall(require("gzreader_touch").actionRow, menu) end
end

--- A tab view that holds a page of our own drawing (the game board, the daily paper): a list view like the other
--- tabs' (ZenOS's status row with `label` as its title, the tab bar under it), its rows' space given to the page.
--- opts: id (the tab's), label, make(w, h, menu) → the page widget for that space (an InputContainer that paints
--- at the x, y it's given and takes its taps there), on_close(). Returns the view (shown), or nil over a book
--- (no tab bar there: the caller shows its full-screen page).
function Tabs.host(opts)
    if Tabs.overBook() then return nil end
    pcall(Tabs.closeOthers, opts.id)
    local Menu = require("ui/widget/menu")
    local menu = Menu:new{
        title = opts.label, item_table = {}, covers_fullscreen = true, is_borderless = true,
        is_popout = false, title_bar_fm_style = true,
        _gz_navbar_tab_id = opts.id, _gz_host = true,
    }
    menu._gz_navbar_tab_id = opts.id
    menu.key_events = menu.key_events or {}
    menu.key_events.LeftButtonTap = nil
    pcall(Tabs.decorate, menu, opts.label)
    -- the title is the status row alone: the subtitle's line under it goes to the page (a list's title keeps it)
    pcall(function()
        local tb = menu.title_bar
        local group = tb and tb.title_group
        if not (group and #group >= 4) then return end
        local VerticalSpan = require("ui/widget/verticalspan")
        local old = group[4]
        group[4] = VerticalSpan:new{ width = 0 }
        if old and old.free then pcall(old.free, old) end
        group:resetLayout()
        tb.titlebar_height = group:getSize().h + require("device").screen:scaleBySize(4)
        if tb.dimen then tb.dimen.h = tb.titlebar_height end
        -- (the title bar keeps its size once made: said again, so the page starts where the title now ends)
        tb._size = { w = tb.dimen and tb.dimen.w or tb.width, h = tb.titlebar_height }
    end)
    -- the page in the rows' place, made again when the space changes (a turn of the screen)
    menu.updateItems = function(m, _select_number, no_recalculate_dimen)
        local old_dimen = m.dimen and m.dimen:copy()
        m:_recalculateDimen(no_recalculate_dimen)
        -- (down to the tab bar: with one page there's no page line at the foot to keep room for)
        local top = m.title_bar and math.max(m.title_bar:getHeight(), m.title_bar:getSize().h) or 0
        local w, h = m.item_dimen.w, math.max(m.available_height, (m.inner_dimen and m.inner_dimen.h or 0) - top)
        m.page, m.page_num = 1, 1
        m.layout = {}
        local page = m._gz_page
        if not page or page._gz_w ~= w or page._gz_h ~= h then
            if page and page.onCloseWidget then pcall(page.onCloseWidget, page) end
            page = opts.make(w, h, m)
            page._gz_w, page._gz_h = w, h
            m._gz_page = page
        end
        m.item_group:clear()
        if m.page_info then m.page_info:resetLayout() end
        if m.return_button then m.return_button:resetLayout() end
        if m.content_group then m.content_group:resetLayout() end
        table.insert(m.item_group, page)
        pcall(m.updatePageInfo, m, 1)
        UIManager:setDirty(m.show_parent or m, function()
            return "ui", old_dimen and old_dimen:combine(m.dimen) or m.dimen
        end)
    end
    -- Alt + Q, W, E… switch the bottom tabs (as in the other tabs)
    local digits = { "1", "2", "3", "4", "5", "6", "7", "8", "9" }
    local row = { "Q", "W", "E", "R", "T", "Y", "U", "I", "O" }
    menu.key_events.GzTabKey = { { "Alt", digits }, { "Alt", row } }
    menu.onGzTabKey = function(m, _args, key)
        UIManager:close(m)
        UIManager:nextTick(function()
            local FileManager = require("apps/filemanager/filemanager")
            local fc = FileManager.instance and FileManager.instance.file_chooser
            if fc and fc.onKeyPress then fc:onKeyPress(key) end
        end)
        return true
    end
    local orig_close = menu.onCloseWidget
    menu.onCloseWidget = function(m, ...)
        m._gz_closed = true
        if opts.on_close then pcall(opts.on_close) end
        if orig_close then return orig_close(m, ...) end
    end
    menu:updateItems(1)
    UIManager:show(menu)
    return menu
end

--- Close every window above the file manager (or the open book): a full-screen
--- view of ours and whatever it opened over itself (the daily paper and a story
--- read from it, the game board and a game, a dialog). Top first, so each one's
--- own close handling runs while what's under it is still there. `widget` is
--- closed even when it isn't on the screen's list (yet). Returns how many closed.
function Tabs.closeAbove(widget)
    local stack = UIManager._window_stack or {}
    local fm_mod = package.loaded["apps/filemanager/filemanager"]
    local reader_mod = package.loaded["apps/reader/readerui"]
    local fm = type(fm_mod) == "table" and fm_mod.instance or nil
    local reader = type(reader_mod) == "table" and reader_mod.instance or nil
    local base = 0
    for i, w in ipairs(stack) do
        if w.widget ~= nil and (w.widget == fm or w.widget == reader) then base = i end
    end
    local close, seen = {}, {}
    for i = #stack, base + 1, -1 do
        local w = stack[i].widget
        if w and not seen[w] then seen[w] = true; close[#close + 1] = w end
    end
    if widget and not seen[widget] and widget ~= fm and widget ~= reader then table.insert(close, 1, widget) end
    for _i, w in ipairs(close) do UIManager:close(w) end
    return #close
end

--- The Home key (or the quick panel's Home) from a full-screen view of ours
--- (the daily paper, the game board, the audiobook player, Settings): close
--- everything above the file manager and open the default tab (Home), like the
--- Home key does in the file manager. In a book (no file manager), the
--- reader's Home.
function Tabs.goHome(widget)
    Tabs.closeAbove(widget)
    -- at once (not on the next tick): closing and Home make one screen refresh
    local FileManager = require("apps/filemanager/filemanager")
    local fm = FileManager.instance
    if fm and fm.onHome then
        fm:onHome()
        return true
    end
    local ok, ReaderUI = pcall(require, "apps/reader/readerui")
    local reader = ok and ReaderUI.instance
    if reader and reader.onHome then reader:onHome() end
    return true
end

return Tabs
