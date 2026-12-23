--[[--
The Notes tab beside a book (the quick panel's Notes tile while reading, on
a big screen: gzreader_splitview.lua's `Split.notes`). While it's open, the
notes' screens (the board, a note's page, the editor) are laid out in the
notes' part of the screen instead of the whole of it, and shown there; a
touch on the book's part goes to the book (its pages turn as usual).

- `NotesPane.rect`: { x, y, w, h } while the notes are beside a book, else nil.
- `NotesPane.size()`: the width and height to lay out in (the pane's, or the screen's).
- `NotesPane.show(widget, refresh)`: UIManager:show, in the pane when there's one
  (and the book's touches passed on); as ever when there isn't.
]]

local Device = require("device")
local UIManager = require("ui/uimanager")
local Screen = Device.screen

local NotesPane = { rect = nil }

function NotesPane.active() return NotesPane.rect ~= nil end

--- The width and height the notes' screens are laid out in.
function NotesPane.size()
    local r = NotesPane.rect
    if r then return r.w, r.h end
    return Screen:getWidth(), Screen:getHeight()
end

--- Is (x, y) on the screen in the pane?
function NotesPane.inside(x, y)
    local r = NotesPane.rect
    return r == nil or (x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h)
end

--- `widget` takes the book's touches no more: a gesture outside the pane goes to the book.
function NotesPane.passOn(widget)
    if widget._gz_pane_passes then return widget end
    widget._gz_pane_passes = true
    local own = widget.handleEvent
    widget.handleEvent = function(w, event)
        if NotesPane.rect and event.handler == "onGesture" then
            local ges = event.args and event.args[1]
            local pos = ges and ges.pos
            if pos and not NotesPane.inside(pos.x, pos.y) then
                local rd = package.loaded["apps/reader/readerui"]
                local ui = type(rd) == "table" and rd.instance
                if ui then return ui:handleEvent(event) end
                return true
            end
        end
        return own(w, event)
    end
    return widget
end

--- Shows `widget`: in the pane (its corner there) while there's one.
function NotesPane.show(widget, refresh)
    widget._gz_private_note = true
    local r = NotesPane.rect
    if not r then return UIManager:show(widget, refresh) end
    widget.covers_fullscreen = false
    NotesPane.passOn(widget)
    return UIManager:show(widget, refresh or "ui", nil, r.x, r.y)
end

return NotesPane
