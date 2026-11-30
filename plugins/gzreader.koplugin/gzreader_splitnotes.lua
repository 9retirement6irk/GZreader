--[[--
Your notes beside the book (the quick panel's Notes tile in a book, on a big
screen: gzreader_splitview.lua's `Split.notes`). The book keeps its part of
the screen; the other part lists your notes, newest first:

- a note that's a drawing (a name, tags and its pages) opens on its pages in
  the side-by-side drawing editor (the same one New note opens), and Done
  saves it and comes back to the list;
- a note with words opens here to read (it scrolls), with Edit (the note's
  full-page editor; the book has the whole screen again) and ‹ Notes.

The ✕ closes the list and the book has the whole screen again. Taps and
swipes on the book's part go to the book (its pages turn as usual).

`SplitNotes.entries(notes)` is what's listed, on its own (tested).
]]

local Device = require("device")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local Log = require("gzreader_log")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local Screen = Device.screen

local SplitNotes = {
    current = nil, -- (the pane shown)
}

local function Notes() return require("gzreader_notes") end

--- What's listed: the notes not archived, as { memo, title, preview, drawing }.
--- `notes`: the Notes tab's notes (newest first, as kept). Pure but for the
--- notes' own helpers.
function SplitNotes.entries(notes)
    local NewDrawing = require("gzreader_newdrawing")
    local out = {}
    for _i, m in ipairs(type(notes) == "table" and notes or {}) do
        if type(m) == "table" and m.state ~= "ARCHIVED" and m.archived ~= true then
            local content = tostring(m.content or "")
            local drawn = Notes().drawings(m)[1] ~= nil
            local named = drawn and NewDrawing.parse(content)
            local title, preview
            if named then
                title = named ~= "" and named or _("Drawing")
                preview = _("A drawing")
            else
                local heading, rest = Notes().headingAndRest(content)
                local first = rest:match("^[^\n]+")
                title = heading or first or (drawn and _("Drawing")) or _("Empty note")
                preview = heading and first or (rest:match("^[^\n]+\n([^\n]+)")) or ""
            end
            out[#out + 1] = { memo = m, title = title, preview = preview, drawing = named ~= nil and named ~= false }
        end
    end
    return out
end

---------------------------------------------------------------- the pane

--- A window in the notes' part of the screen: what's in it gets taps there;
--- taps and swipes elsewhere (the book's part) go to the book.
local Pane = InputContainer:extend{ covers_fullscreen = false, name = "notes beside the book" }

function Pane:handleEvent(event)
    if event.handler == "onGesture" then
        local ges = event.args and event.args[1]
        local pos = ges and ges.pos
        if pos and not (pos.x >= self.dimen.x and pos.x < self.dimen.x + self.dimen.w and pos.y >= self.dimen.y and pos.y < self.dimen.y + self.dimen.h) then
            local rd = package.loaded["apps/reader/readerui"]
            local ui = type(rd) == "table" and rd.instance
            if ui then return ui:handleEvent(event) end
            return true
        end
    end
    return InputContainer.handleEvent(self, event)
end

function Pane:onCloseWidget()
    if SplitNotes.current == self then SplitNotes.current = nil end
end

--- The list of notes in rect `pane` (on_pick(entry), on_close()).
local function listPane(pane, entries, on_pick, on_close)
    local Menu = require("ui/widget/menu")
    local p = Pane:new{ dimen = Geom:new(pane) }
    local items = {}
    for _i, e in ipairs(entries) do
        items[#items + 1] = { text = (e.drawing and "\u{270E} " or "") .. e.title, mandatory = nil,
            callback = function() on_pick(e) end }
    end
    if #items == 0 then items[1] = { text = _("No notes yet. New note writes one beside the book."), dim = true, callback = function() end } end
    local menu = Menu:new{
        title = _("Notes"), item_table = items, width = pane.w, height = pane.h, is_popout = false, is_borderless = true,
        show_parent = p, covers_fullscreen = false,
        close_callback = function() on_close() end,
    }
    p[1] = menu
    return p
end

--- One note to read in rect `pane`: back() to the list, edit() its editor.
local function notePane(pane, entry, back, edit, on_close)
    local Blitbuffer = require("ffi/blitbuffer")
    local ButtonTable = require("ui/widget/buttontable")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local ScrollTextWidget = require("ui/widget/scrolltextwidget")
    local TitleBar = require("ui/widget/titlebar")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local Font = require("ui/font")
    local p = Pane:new{ dimen = Geom:new(pane) }
    local title = TitleBar:new{ width = pane.w, title = entry.title, with_bottom_line = true, show_parent = p,
        close_callback = function() on_close() end }
    local buttons = ButtonTable:new{ width = pane.w - Screen:scaleBySize(20), show_parent = p, buttons = { {
        { text = "\u{2039} " .. _("Notes"), callback = function() back() end },
        { text = _("Edit"), callback = function() edit() end },
    } } }
    local pad = Screen:scaleBySize(10)
    local text_h = pane.h - title:getHeight() - buttons:getSize().h - pad * 3
    local Sticky = require("gzreader_sticky")
    local lines = {}
    local skipped = false
    for _i, l in ipairs(Sticky.lines(tostring(entry.memo.content or ""))) do
        -- (its heading is the title above: not again)
        if l.kind == "heading" and not skipped and Sticky.plain(l.text) == entry.title then
            skipped = true
        elseif l.kind == "check" then lines[#lines + 1] = (l.done and "\u{2611} " or "\u{2610} ") .. Sticky.plain(l.text)
        else lines[#lines + 1] = Sticky.plain(l.text or "") end
    end
    local body = ScrollTextWidget:new{ text = table.concat(lines, "\n"), face = Font:getFace("cfont", 18), width = pane.w - pad * 2,
        height = math.max(Screen:scaleBySize(80), text_h), dialog = p }
    p[1] = FrameContainer:new{ width = pane.w, height = pane.h, padding = 0, margin = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{ align = "center", title,
            FrameContainer:new{ padding = pad, bordersize = 0, body },
            buttons } }
    return p
end

--- Shows the list in `pane` (the Split's notes part). Calls `split` (gzreader_splitview) for the rest.
function SplitNotes.show(plugin, pane, split)
    local N = Notes()
    if not N.notes then pcall(N.loadCache, plugin) end
    local entries = SplitNotes.entries(N.sorted and N.sorted(N.notes or {}, plugin) or N.notes)
    local shown
    local function close()
        if shown then UIManager:close(shown) end
        shown = nil
        split.closed()
    end
    local function swap(w)
        if shown then UIManager:close(shown) end
        shown = w
        SplitNotes.current = w
        UIManager:show(w, "ui", nil, pane.x, pane.y)
    end
    local list
    local function pick(e)
        if e.drawing then
            -- its pages in the side-by-side editor; Done comes back to the list
            if shown then UIManager:close(shown); shown = nil end
            Log.info("split view: a drawing note opened beside the book")
            split.openNote(plugin, e.memo, function() SplitNotes.show(plugin, pane, split) end)
            return
        end
        swap(notePane(pane, e, function() swap(list()) end, function()
            -- the note's full-page editor: the book has the whole screen again
            if shown then UIManager:close(shown); shown = nil end
            split.closed()
            N.showNote(plugin, e.memo)
        end, close))
    end
    list = function() return listPane(pane, entries, pick, close) end
    swap(list())
    Log.info("split view: notes listed beside the book:", #entries)
    return shown
end

return SplitNotes
