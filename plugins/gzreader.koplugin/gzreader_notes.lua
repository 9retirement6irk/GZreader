--[[--
The Notes tab: your Memos notes as sticky notes.

- Board: sticky notes, pinned first (Q, W, E… open one; ◀ ▶ pages). L layout:
  a list, two or three side by side, or Auto; Compact (every note the same
  size, six to a page two side by side) or Full (whole notes, as long as
  they need: gzreader_notelayout.lua). N new note, F filter, L layout,
  S sort, M connection (refresh, connect again, disconnect). (Not the Menu
  key: ZenOS sends it from tab views to the Home menu; a Kindle 4's Menu
  opens Notes.showMenu.)
- Wi-Fi: only to sync (when the tab opens, at most every 5 minutes, or with
  changes waiting; Connection → Refresh any time), to send what you change, and to
  open an attachment not on the Kindle yet. Browsing never needs it:
  notes, and the pictures in them, are kept on the Kindle.
- A note: the whole text, checklist items you tick with their letter key
  (saved to Memos), pictures, tags, place, attachments (PDFs open in the
  reader, pictures in the image viewer). Alt+E edit, Alt+P pin.
- Filters: tag, date, place, with attachments, pinned, search, and search
  by meaning (Memos' AI search, when the Memos has it: Notes.ai).
- Ask your notes: a question answered by your AI key from the notes Memos'
  AI search finds for it (Notes.askNotes).
- Offline: the last notes are kept on the Kindle; changes wait for Wi-Fi.

The board is a KOReader Menu so ZenOS puts its tab bar under it (Notes
replaces Favorites); its page is drawn as sticky notes (gzreader_sticky).
]]

local Blitbuffer = require("ffi/blitbuffer")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local ButtonDialog = require("ui/widget/buttondialog")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local Menu = require("ui/widget/menu")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local lfs = require("libs/libkoreader-lfs")
local Log = require("gzreader_log")
local Memos = require("gzreader_memos")
local NL = require("gzreader_notelayout")
local Sticky = require("gzreader_sticky")
local Touch = require("gzreader_touch")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen = Device.screen
local S = function(px) return Screen:scaleBySize(px) end

local Notes = {
    TAB_ID = "ct_notes",
    KEEP = 100,           -- notes fetched and kept (newest, pinned first); Settings → Notes
    FILES_MB = 25,        -- attachments kept on the Kindle; Settings → Notes
    filter = { kind = "all" },
    notes = nil,          -- the list shown (cache, then fresh from Memos)
}

local KEYS = { "Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P" }

function Notes.client(plugin)
    plugin.store.memos = plugin.store.memos or {}
    return Memos:new(plugin.store.memos)
end

--- Settings → Notes (kept when you disconnect).
function Notes.prefs(plugin)
    plugin.store.notes_prefs = plugin.store.notes_prefs or {}
    local p = plugin.store.notes_prefs
    p.keep = tonumber(p.keep) or Notes.KEEP
    p.files_mb = tonumber(p.files_mb) or Notes.FILES_MB -- 0: no limit
    return p
end

---------------------------------------------------------------- views

--- The board's view: one for everyone (the owner, 2026-12-16: "notes view will always show as compact
--- notes with scrolling and use auto as many as fit"): as many columns as fit the screen, every
--- note in a place of the same size, a short note only as tall as its words. No Layout choices:
--- what was kept of them (notes_prefs.columns, .display, .scroll) is left alone and not read.
Notes.VIEW = { columns = "auto", display = "compact" }
function Notes.view(_plugin) return Notes.VIEW end

--- How many columns Auto gives on a board `width` pixels wide (the screen's).
function Notes.autoColumns(width)
    return NL.columns("auto", width or Screen:getWidth(), S(NL.AUTO_MIN_W))
end

--- Touch Kindles: the board is one long page that a swipe or a drag up or down moves by rows, with
--- a scroll bar and no page number or arrows under it. Kindles with keys turn pages.
function Notes.scrolling(_plugin)
    return Touch.on() == true
end

--- Scrolling: where the notes are for a scroll of `y` pixels. `view_h`: the
--- room for notes (the page number and arrows aren't shown, so down to the
--- bottom); `fit`: the rows that fit whole. The notes move by whole rows, as
--- the Library's list does (the owner, 2026-12-14: before, a part of the next
--- row showed at the bottom and a drag left rows cut off anywhere), so `y` is
--- kept at a row's top. Returns { y (kept between 0 and the end), cell_h (a
--- row's height: `fit` rows fill the room), first (the first row shown, from
--- 0), shift (always 0: no row is cut off), rows (rows drawn), max_y }.
function Notes.scrollLayout(y, view_h, fit, total_rows)
    fit = math.max(1, fit or 1)
    local cell_h = math.max(1, math.floor(view_h / fit))
    local max_y = math.max(0, total_rows - fit) * cell_h
    local first = math.floor((math.max(0, tonumber(y) or 0)) / cell_h + 0.5)
    first = math.max(0, math.min(max_y / cell_h, first))
    local rows = math.min(total_rows - first, fit)
    return { y = first * cell_h, cell_h = cell_h, first = first, shift = 0, rows = math.max(0, rows), max_y = max_y }
end

--- Scrolling: where a move of `dy` pixels from `y` ends (pure): on a row's top, a row at least
--- for a move of a quarter of a row or more, between 0 and `max_y`.
function Notes.scrollEnd(y, dy, cell_h, max_y)
    cell_h = math.max(1, cell_h or 1)
    local from = math.floor((y or 0) / cell_h + 0.5)
    local rows = math.floor(math.abs(dy) / cell_h + 0.5)
    if rows == 0 and math.abs(dy) >= cell_h / 4 then rows = 1 end
    local to = from + (dy < 0 and -rows or rows)
    return math.max(0, math.min(math.floor((max_y or 0) / cell_h), to)) * cell_h
end

---------------------------------------------------------------- notes in columns

-- Touch Kindles: the notes fill the page in columns, each note as tall as it needs straight under
-- the one above it, as the Memos web page lays them out (the owner, 2026-12-16: "I want the notes
-- to fill the page and not just be on a fixed grid layout"). Each next note goes in the column
-- that's shortest so far, so the columns stay about level and the notes run in order across them.

--- Place the next notes (pure). `st`: { pos = {}, col_h = { 0, … one per column }, n = notes placed };
--- `total`: how many notes there are; `height(i)`: note i's room (its paper and the gap under it);
--- places notes until every note that starts above `until_y` is placed, and note `until_i` is.
--- pos[i] = { col, y, h }. Returns st.
function Notes.masonry(st, total, height, until_y, until_i)
    local cols = #st.col_h
    while st.n < total do
        local col = 1
        for c = 2, cols do
            if st.col_h[c] < st.col_h[col] then col = c end
        end
        if st.col_h[col] >= (until_y or 0) and st.n >= (until_i or 0) then break end
        st.n = st.n + 1
        local h = math.max(1, height(st.n))
        st.pos[st.n] = { col, st.col_h[col], h }
        st.col_h[col] = st.col_h[col] + h
    end
    return st
end

--- The notes on screen for a scroll of `y` (pure): { [col] = { i, … } } in order down each column
--- (a note counts when any of it is between y and y + view_h), first (the lowest i shown, or nil),
--- count, and base: where the highest of the columns' first notes starts (at most y).
function Notes.masonryShown(st, y, view_h)
    local out = { cols = {}, count = 0, base = y }
    for c = 1, #st.col_h do out.cols[c] = {} end
    for i = 1, st.n do
        local p = st.pos[i]
        if p[2] + p[3] > y and p[2] < y + view_h then
            local list = out.cols[p[1]]
            list[#list + 1] = i
            out.count = out.count + 1
            if not out.first or i < out.first then out.first = i end
            if #list == 1 and p[2] < out.base then out.base = p[2] end
        end
    end
    return out
end

--- Where a move of `dy` from `y` ends (pure): on the top of a note (so the page starts with a whole
--- note in one column at least), the next one on for any move of `least` or more that would
--- otherwise stay, between 0 and `max_y` (nil: more notes to come, no end yet).
function Notes.masonryEnd(st, y, dy, max_y, least)
    local want = (y or 0) + dy
    if max_y and want >= max_y then return math.max(0, max_y) end -- (past the last notes: the end)
    local best, next_on
    for i = 1, st.n do
        local top = st.pos[i][2]
        if not best or math.abs(top - want) < math.abs(best - want) then best = top end
        if dy > 0 and top > y and (not next_on or top < next_on) then next_on = top end
        if dy < 0 and top < y and (not next_on or top > next_on) then next_on = top end
    end
    best = best or 0
    if best == y and math.abs(dy) >= (least or 0) and next_on then best = next_on end
    if max_y and best > max_y then best = math.max(0, max_y) end
    return math.max(0, best)
end

--- Scrolling: the dates of the board's rows for its scroll bar (pure): each row's first note's
--- date as the notes are sorted ("created" or "updated"), false for a row of pinned notes when
--- they're kept first (those aren't in date order).
function Notes.rowStamps(items, cols, by, pinned_first)
    local out = {}
    for i = 1, #items, cols do
        local m = items[i] and items[i].memo
        local st = m and (m[by] or m.created)
        out[#out + 1] = (m and not (pinned_first and m.pinned == true) and type(st) == "string") and st or false
    end
    return out
end

--- The quick panel's View on the Notes tab: the one choice left, full screen.
function Notes.showView(plugin)
    local dialog
    dialog = Notes.keyedDialog(_("View"), { { { text = _("Full screen: no tab bar") .. (Notes.fullscreen(plugin) and "  \u{2713}" or ""), align = "left",
        callback = function()
            UIManager:close(dialog)
            Notes.setFullscreen(plugin, not Notes.fullscreen(plugin))
        end } } })
    return dialog
end

--- Full screen (Settings → Notes, the quick panel's View, H or a Kindle 4's Menu): the Notes tab
--- without the tab bar at the bottom (more room for notes). The X button at the end of the
--- board's buttons leaves it; Back or the quick panel's Home leave the tab.
Notes.FULLSCREEN_NAME = "gz_notes_fullscreen"
function Notes.fullscreen(plugin) return Notes.prefs(plugin).fullscreen == true end

function Notes.setFullscreen(plugin, on)
    local p = Notes.prefs(plugin)
    if (p.fullscreen == true) == (on == true) then return end
    p.fullscreen = on == true or nil
    plugin:save()
    Log.info("notes: full screen", on == true)
    -- (ZenOS adds the tab bar when a tab view is made: the board is made again)
    local b = Notes.board
    if b and not b._gz_closed then
        local page_note = b._gz_first
        UIManager:close(b)
        local nb = Notes.show(plugin)
        if nb and page_note then nb._gz_goto = page_note; Notes.reloadBoard(true) end
    end
end

---------------------------------------------------------------- sorting

Notes.SORTS = { { "created", _("Date created") }, { "updated", _("Date edited") } }

--- How the notes are sorted (the Notes tab's Sort button, or S):
--- { by = "created"|"updated", reverse = bool (oldest first), pinned = bool (pinned first) }.
function Notes.sort(plugin)
    local p = Notes.prefs(plugin)
    return { by = p.sort == "updated" and "updated" or "created", reverse = p.sort_reverse == true,
        pinned = p.sort_pinned ~= false }
end

--- Memos' order_by for it ("pinned desc, create_time desc" by default).
function Notes.orderBy(plugin)
    local so = Notes.sort(plugin)
    local field = (so.by == "updated" and "update_time" or "create_time") .. (so.reverse and " asc" or " desc")
    return so.pinned and ("pinned desc, " .. field) or field
end

--- `list` in that order, on the Kindle too (notes kept from before, notes
--- written here and not sent yet, a sync through a computer).
function Notes.sorted(list, plugin)
    local so = Notes.sort(plugin)
    local key = so.by == "updated" and "updated" or "created"
    local out, pos = {}, {}
    for i, m in ipairs(list) do out[i] = m; pos[m] = i end
    local function t(m) return tostring(m[key] or m.created or "") end
    table.sort(out, function(a, b)
        if so.pinned and (a.pinned == true) ~= (b.pinned == true) then return a.pinned == true end
        local ta, tb = t(a), t(b)
        if ta ~= tb then
            if so.reverse then return ta < tb end
            return ta > tb
        end
        return pos[a] < pos[b] -- (stable)
    end)
    return out
end

function Notes.setSort(plugin, field, value)
    local p = Notes.prefs(plugin)
    p[field] = value
    plugin:save()
    Log.info("notes: sort", Notes.orderBy(plugin))
    Notes.reloadBoard(false)
    -- (Memos sends the first notes in this order: with more than are kept, others)
    Notes.refresh(plugin, function(ok) if ok then Notes.reloadBoard(false) end end)
end

--- The Notes tab's Sort: "Sort notes by".
function Notes.showSort(plugin)
    local dialog
    local so = Notes.sort(plugin)
    local function pick(fn) return function() UIManager:close(dialog); fn() end end
    local rows = {}
    for _i, sd in ipairs(Notes.SORTS) do
        rows[#rows + 1] = { { text = sd[2] .. (so.by == sd[1] and "  \u{2713}" or ""), align = "left",
            callback = pick(function() Notes.setSort(plugin, "sort", sd[1]) end) } }
    end
    rows[#rows + 1] = { { text = _("Reverse order (oldest first)") .. (so.reverse and "  \u{2713}" or ""), align = "left",
        callback = pick(function() Notes.setSort(plugin, "sort_reverse", not so.reverse or nil) end) } }
    rows[#rows + 1] = { { text = _("Pinned first") .. (so.pinned and "  \u{2713}" or ""), align = "left",
        callback = pick(function() Notes.setSort(plugin, "sort_pinned", (not so.pinned) and true or false) end) } }
    dialog = Notes.keyedDialog(_("Sort notes by"), rows)
    return dialog
end

--- Whether the Notes tab is what's on screen (nothing over the board).
function Notes.onTop()
    local b = Notes.board
    if not b or b._gz_closed then return false end
    local stack = UIManager._window_stack or {}
    local top = stack[#stack]
    return top ~= nil and top.widget == b
end

--- The tags chosen in Settings → Notes → Sync only these tags, or nil (all notes).
function Notes.syncTags(plugin)
    local t = plugin.store.memos and plugin.store.memos.sync_tags
    return (type(t) == "table" and #t > 0) and t or nil
end

--- Your Memos spaces ({ { name = "spaces/…", title }, … }, Memos v0.31) as
--- of the last sync, or nil (a Memos without spaces, or not synced yet).
function Notes.spaces(plugin)
    local t = plugin and plugin.store.memos and plugin.store.memos.spaces
    return (type(t) == "table" and #t > 0) and t or nil
end

--- A space's title ("spaces/family" → "Family"), from the last sync.
function Notes.spaceTitle(plugin, name)
    if not name or name == "" then return nil end
    for _i, sp in ipairs(Notes.spaces(plugin) or {}) do
        if sp.name == name then return sp.title end
    end
    return name:match("^spaces/(.+)$") or name -- (a space not synced yet: its id)
end

local function quote(v) return '"' .. tostring(v):gsub('[\\"]', "\\%0") .. '"' end

--- The whole Memos filter: the synced tags (if chosen) and the board's filter.
function Notes.query(plugin, f)
    local parts = {}
    local tags = Notes.syncTags(plugin)
    if tags then
        local q = {}
        for _i, t in ipairs(tags) do q[#q + 1] = quote(t) end
        parts[#parts + 1] = "tag in [" .. table.concat(q, ", ") .. "]"
    end
    local cel = Notes.cel(f)
    local archived = (f or Notes.filter).kind == "archived"
    -- (a search by meaning: Memos' AI search, with the notes synced as its filter)
    if (f or Notes.filter).kind == "meaning" then
        return Memos.meaning((f or Notes.filter).value, #parts > 0 and parts[1] or nil)
    end
    if cel and not archived then parts[#parts + 1] = cel end
    local q
    if #parts == 1 then q = parts[1]
    elseif #parts > 1 then q = "(" .. table.concat(parts, ") && (") .. ")" end
    -- (the archived notes: Memos lists them by their state, not by a filter)
    if archived then return Memos.archived(q) end
    return q
end

local function closeTop(w, mode) if w then UIManager:close(w, mode or "ui") end end

local function info(text, timeout) UIManager:show(InfoMessage:new{ text = text, timeout = timeout }) end

---------------------------------------------------------------- data

--- Memos' filter (CEL) for the server-side part of the current filter.
function Notes.cel(f)
    f = f or Notes.filter
    if require("gzreader_net").usb then return nil end -- (no Memos to ask: Notes.keep filters here)
    if f.kind == "tag" then return string.format('%q in tags', f.value) end
    if f.kind == "pinned" then return "pinned == true" end
    -- (asked of Memos by state, Notes.query; the kept notes are never shown for it, nor replaced by it)
    if f.kind == "archived" then return Memos.ARCHIVED_MARK end
    if f.kind == "date" then return string.format('created_ts > now - duration("%dh")', f.value * 24) end
    if f.kind == "search" then return string.format("content.contains(%q)", f.value) end
    -- (asked of Memos' AI search, Notes.query: a mark, so the kept notes aren't replaced by its few)
    if f.kind == "meaning" then return Memos.MEANING_MARK end
    if f.kind == "space" then -- ("" for notes in no space)
        return f.value == "" and "space == null" or string.format("space == %q", f.value)
    end
    return nil
end

--- The part done on the Kindle (Memos v0.31 can't filter by place or attachments).
function Notes.keep(m, f)
    f = f or Notes.filter
    if require("gzreader_net").usb then return Notes.keepHere(m, f) end
    if f.kind == "place" then return m.place == f.value end
    if f.kind == "attachments" then return #(m.attachments or {}) > 0 end
    if f.kind == "drawings" then return Notes.hasDrawing(m) end
    -- (until Memos answers, the notes on the board are the others: none of them shown)
    if f.kind == "archived" then return m.archived == true end
    return true
end

--- A note with a drawing (a sheet): the Drawings filter.
function Notes.hasDrawing(m)
    for _i, a in ipairs(m.attachments or {}) do
        if Notes.isDrawing(a) then return true end
    end
    return false
end

--- Every filter, worked out on the Kindle (syncing through a computer: no Memos to ask).
function Notes.keepHere(m, f)
    if f.kind == "tag" then
        for _i, t in ipairs(m.tags or {}) do if t == f.value then return true end end
        return false
    end
    if f.kind == "pinned" then return m.pinned == true end
    if f.kind == "date" then
        local y, mo, d, h, mi, s = tostring(m.created or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
        if not y then return true end
        local t = os.time{ year = tonumber(y), month = tonumber(mo), day = tonumber(d), hour = tonumber(h), min = tonumber(mi), sec = tonumber(s) }
        return t > os.time() - (tonumber(f.value) or 0) * 86400 - 86400
    end
    if f.kind == "search" then return tostring(m.content or ""):lower():find(tostring(f.value):lower(), 1, true) ~= nil end
    if f.kind == "meaning" then return Notes.roughlyAbout(m, f.value) end
    if f.kind == "place" then return m.place == f.value end
    if f.kind == "attachments" then return #(m.attachments or {}) > 0 end
    if f.kind == "drawings" then return Notes.hasDrawing(m) end
    if f.kind == "space" then return (m.space or "") == f.value end
    return true
end

--- The notes the board shows. While they're the saved copy (every note kept
--- on the Kindle, before Memos has answered for this filter, or when it
--- can't be reached) the filter is worked out here.
function Notes.visible()
    local out = {}
    local here = Notes.from_cache == true
    for _i, m in ipairs(Notes.notes or {}) do
        local ok
        if here then ok = Notes.keepHere(m, Notes.filter) else ok = Notes.keep(m) end
        if ok then out[#out + 1] = m end
    end
    return out
end

function Notes.filterLabel(f)
    f = f or Notes.filter
    if f.kind == "tag" then return "#" .. f.value end
    if f.kind == "date" then return f.label end
    if f.kind == "place" then return f.value end
    if f.kind == "attachments" then return _("With attachments") end
    if f.kind == "drawings" then return _("Drawings") end
    if f.kind == "pinned" then return _("Pinned") end
    if f.kind == "archived" then return _("Archived") end
    if f.kind == "search" then return "\u{201C}" .. f.value .. "\u{201D}" end
    if f.kind == "meaning" then return T(_("About \u{201C}%1\u{201D}"), f.value) end
    if f.kind == "space" then return f.value == "" and _("No space") or (f.label or f.value) end
    return _("All notes")
end

--- Until Memos' AI search answers (or when it can't be reached), a search by
--- meaning shows the kept notes with any of its longer words in them.
function Notes.roughlyAbout(m, q)
    local text = tostring(m.content or ""):lower()
    for w in tostring(q or ""):lower():gmatch("[%w\128-\255]+") do
        if #w >= 4 and text:find(w, 1, true) then return true end
    end
    return false
end

--- What Memos' AI does here (its instance profile, from the last refresh):
--- { semantic_search, tag_suggestions }; all false before Memos has said,
--- or syncing through a computer.
function Notes.ai(plugin)
    if require("gzreader_net").usb then return {} end
    local a = plugin and plugin.store.memos and plugin.store.memos.ai_features
    return type(a) == "table" and a or {}
end

--- Notes from the cache (shown at once), with queued changes applied.
function Notes.loadCache(plugin)
    local cache = Memos.loadCache()
    Notes.notes = cache and cache.notes or {}
    Notes.cached_at = cache and cache.at
    Notes.from_cache = true -- (all the kept notes: Notes.visible filters them here)
    Notes.applyQueue(plugin)
end

--- Show local changes not yet in Memos (new notes, edits, ticks, pins).
function Notes.applyQueue(plugin)
    local store = plugin.store.memos or {}
    for _i, q in ipairs(store.queue or {}) do
        if q.op == "create" then
            local seen = false
            for _j, m in ipairs(Notes.notes) do if m.local_id == q.id then seen = true end end
            if not seen then
                table.insert(Notes.notes, 1, { local_id = q.id, content = q.content, tags = Notes.tagsIn(q.content),
                    created = os.date("!%Y-%m-%dT%H:%M:%SZ", q.at), attachments = Notes.queuedAttachments(q), pinned = false,
                    pending = true, visibility = q.visibility, space = q.space })
            end
        else
            for _j, m in ipairs(Notes.notes) do
                if m.name == q.name then
                    if q.op == "update" then
                        m.content = q.content; m.tags = Notes.tagsIn(q.content)
                        if q.visibility then m.visibility = q.visibility end
                        if q.space then m.space = q.space ~= "" and q.space or nil end
                    end
                    if q.op == "pin" then m.pinned = q.pinned end
                    if q.op == "archive" then m.archived = q.archived or nil end
                    m.pending = true
                end
            end
            -- archived, brought back or deleted: off this list until Memos says otherwise
            if q.op == "delete" or q.op == "archive" then Notes.drop(q.name, q.op == "archive" and q.archived) end
        end
    end
end

--- Note `name` taken off the board's list: deleted (`archived` nil), or
--- archived / brought back (`archived` true / false) and so not in the
--- list being shown (the Archived notes, or the others).
function Notes.drop(name, archived)
    local showing_archived = Notes.filter and Notes.filter.kind == "archived"
    if archived ~= nil and (archived == true) == showing_archived then return false end
    for i = #(Notes.notes or {}), 1, -1 do
        if Notes.notes[i].name == name then table.remove(Notes.notes, i) end
    end
    return true
end

--- An opened note's screen (NoteView) for `m` closed: archived or deleted
--- from its editor or drawing, it would show a note that's gone.
function Notes.closeViews(m)
    for _i, w in ipairs(UIManager._window_stack or {}) do
        local v = w.widget
        if v.memo and (v.scroller or v.gz_deck) and (v.memo == m or (m.name and v.memo.name == m.name)) then
            v.closed = true
            UIManager:close(v)
        end
    end
end

--- Archive a note (`archived` true) or bring it back from the archive
--- (false): queued and sent soon, off the board's list at once.
function Notes.archive(plugin, m, archived)
    if not m.name then info(_("This note isn't in Memos yet; archive it once it's sent."), 3); return false end
    Notes.enqueue(plugin, { op = "archive", name = m.name, archived = archived == true })
    m.archived = archived == true or nil
    Notes.drop(m.name, archived == true)
    Notes.closeViews(m)
    Log.info("notes: a note", archived and "archived" or "brought back from the archive")
    Notes.sendSoon(plugin)
    Notes.reloadBoard(true)
    return true
end

--- Delete a note for good (asked first by the caller). A note not sent yet
--- is only taken out of the queue (and its drawings' files with it).
function Notes.delete(plugin, m)
    local store = plugin.store.memos
    if m.name then
        -- (its other changes waiting to be sent: no longer worth sending)
        local left = {}
        for _i, q in ipairs(store.queue or {}) do
            if q.name ~= m.name or q.op == "delete" then left[#left + 1] = q end
        end
        store.queue = left
        Notes.enqueue(plugin, { op = "delete", name = m.name })
        Notes.drop(m.name)
        Notes.sendSoon(plugin)
    elseif m.local_id then
        local left = {}
        for _i, q in ipairs(store.queue or {}) do
            if q.id == m.local_id then
                for _k, d in ipairs(Memos.queuedDrawings(q)) do if d.path then os.remove(d.path) end end
            else
                left[#left + 1] = q
            end
        end
        store.queue = left
        plugin:save()
        for i = #(Notes.notes or {}), 1, -1 do
            if Notes.notes[i].local_id == m.local_id then table.remove(Notes.notes, i) end
        end
    end
    Notes.closeViews(m)
    Log.info("notes: a note deleted", m.name and "(in Memos)" or "(not sent yet)")
    Notes.reloadBoard(true)
    return true
end

--- Asks, then deletes (`after`: once it's gone).
function Notes.confirmDelete(plugin, m, after)
    local ConfirmBox = require("ui/widget/confirmbox")
    UIManager:show(ConfirmBox:new{
        text = _("Delete this note for good?\n\nIt's deleted in Memos too, with its drawings and attachments. Archive it instead to keep it out of the way."),
        ok_text = _("Delete"),
        ok_callback = function()
            Notes.delete(plugin, m)
            if after then after() end
        end,
    })
end

--- A queued note's drawings as attachments the board can show before
--- they're in Memos (`Notes.showDrawingNow` puts their files where the board looks).
function Notes.queuedAttachments(q)
    local out = {}
    for k, d in ipairs(Memos.queuedDrawings(q)) do
        if d.filename then
            out[#out + 1] = { name = "attachments/local-" .. tostring(q.id) .. (k > 1 and ("-" .. k) or ""),
                filename = d.filename, type = d.type or "image/png" }
        end
    end
    return out
end

--- Drawings (memos' `drawing-…canvas.png` attachments) show in the note,
--- as big as there's room for: enlarged at most this many times.
Notes.DRAWING_GROW = 3

--- True for a memos drawing (an attachment named like one).
function Notes.isDrawing(att)
    return type(att) == "table" and require("gzreader_drawing").isDrawingName(att.filename)
end

--- Note `m`'s drawings that aren't already pictures in its text: the note's
--- page shows them after its text, the board as its picture.
function Notes.drawings(m)
    local inline = {}
    for _i, l in ipairs(Sticky.imageLines(m.content)) do
        local uid = tostring(l.src):match("/file/attachments/([^/%?]+)")
        if uid then inline[uid] = true end
    end
    local out = {}
    for _i, a in ipairs(m.attachments or {}) do
        if Notes.isDrawing(a) and not inline[tostring(a.name):match("attachments/(.+)$") or ""] then out[#out + 1] = a end
    end
    return out
end

--- A note's first heading (its text) and the rest of its preview without
--- that heading: a note with a drawing shows the heading above it.
function Notes.headingAndRest(content)
    local heading, rest = nil, {}
    for _i, l in ipairs(Sticky.lines(content)) do
        if l.kind == "heading" and not heading then heading = Sticky.plain(l.text)
        elseif l.kind == "check" then rest[#rest + 1] = (l.done and "\u{2611} " or "\u{2610} ") .. Sticky.plain(l.text)
        elseif l.kind == "heading" then rest[#rest + 1] = Sticky.plain(l.text)
        elseif l.kind == "text" and l.text:match("%S") and not Sticky.tagsOnly(l.text) then rest[#rest + 1] = Sticky.plain(l.text) end
    end
    if heading and not heading:match("%S") then heading = nil end
    return heading, (table.concat(rest, "\n"):gsub("^%s+", ""))
end

--- The size picture `a` (w x h in its file) is drawn at, for max_w x max_h:
--- { w, h, grow }. A drawing is enlarged to fit too (DRAWING_GROW times at
--- most); a photo only shrinks.
function Notes.fitPicture(a, w, h, max_w, max_h)
    local grow = Notes.isDrawing(a) and Notes.DRAWING_GROW or nil
    local fw, fh = Sticky.fitSize(w, h, max_w, max_h, grow)
    return { w = fw, h = fh, grow = grow }
end

--- A picture the board asked for is here (`path`: its file, when that's known): Notes.arrived.
function Notes.redrawBoard(path) return Notes.arrived(path) end

--- A drawing, as big as fits max_w x max_h (enlarged up to DRAWING_GROW
--- times), framed; nil when it isn't on the Kindle yet: then it's fetched
--- (Wi-Fi up) and on_ready() runs once it's here.
function Notes.drawingWidget(plugin, att, max_w, max_h, on_ready)
    local path = Memos.filePath(att)
    if lfs.attributes(path, "mode") ~= "file" then
        Notes.fetchFile(plugin, att, on_ready)
        return nil
    end
    local bb = Sticky.picture(path, max_w, max_h, Notes.DRAWING_GROW)
    if not bb then return nil end
    return FrameContainer:new{ padding = 0, bordersize = Size.border.thin, ImageWidget:new{ image = bb, image_disposable = true } }
end

--- Over each sheet of a note with several: "Page 2 of 3" (keyboard Kindles: and the key that opens it).
--- Note `m`'s own drawings: its drawings without the writing on its PDFs
--- (gzreader_pdfmarkup: those open on their PDF, as the Memos fork shows them).
function Notes.ownDrawings(m)
    local PdfMarkup = require("gzreader_pdfmarkup")
    local out = {}
    for _i, a in ipairs(Notes.drawings(m)) do
        if not PdfMarkup.isWriting(a, m.attachments) then out[#out + 1] = a end
    end
    return out
end

--- The PDF of note `m` that drawing `a` is writing on, and its page; nil when it isn't.
function Notes.writingOf(m, a)
    local PdfMarkup = require("gzreader_pdfmarkup")
    if type(a) ~= "table" or a.link then return nil end
    for _i, pdf in ipairs(m and m.attachments or {}) do
        if pdf ~= a and PdfMarkup.isPdf(pdf) and not pdf.link then
            local n = PdfMarkup.pageOf(pdf.filename, a.filename)
            if n then return pdf, n end
        end
    end
    return nil
end

function Notes.pageCaption(i, n, key)
    local text = T(_("Page %1 of %2"), i, n)
    return key and (text .. "  \u{00B7}  " .. T(_("%1 opens it"), key)) or text
end

--- A drawing changed in a note already in Memos (`drawing`: { path,
--- filename } or { removed = true }): queued (its new file over the old one,
--- the note's first drawing gone, or a first drawing added), and shown here
--- at once.
function Notes.saveDrawing(plugin, memo, drawing)
    local att = Notes.ownDrawings(memo)[1]
    if drawing.removed then
        if not att then return end
        Notes.enqueue(plugin, { op = "undraw", name = memo.name, attachment = att.name, original = att.filename })
        for i, a in ipairs(memo.attachments or {}) do
            if a == att then table.remove(memo.attachments, i); break end
        end
        Log.info("notes: a drawing taken off a note")
    elseif att then
        Notes.enqueue(plugin, { op = "redraw", name = memo.name, attachment = att.name, original = att.filename,
            drawing = { path = drawing.path, filename = drawing.filename } })
        local src = io.open(drawing.path, "rb")
        local data = src and src:read("*a")
        if src then src:close() end
        local dst = data and io.open(Memos.filePath(att), "wb")
        if dst then dst:write(data); dst:close() end
        Notes.pic_sizes[Memos.filePath(att)] = nil
        Log.info("notes: a drawing edited")
    else
        local q = Notes.enqueue(plugin, { op = "attach", name = memo.name,
            drawing = { path = drawing.path, filename = drawing.filename } })
        Notes.showDrawingNow(q)
        memo.attachments = memo.attachments or {}
        table.insert(memo.attachments, Notes.queuedAttachments(q)[1])
        Log.info("notes: a drawing added to a note")
    end
    -- (kept note images, if the board keeps them, show the old drawing: drawn again)
    if Notes.dropImages then pcall(Notes.dropImages, true) end
    Notes.sendSoon(plugin)
end

--- Photos picked from Immich for note `memo` (already in Memos): queued to
--- go with it as attachments, as the fork's Insert image → From Immich does,
--- and shown here at once.
function Notes.addPhotos(plugin, memo, photos)
    local list = {}
    for _i, f in ipairs(photos or {}) do list[#list + 1] = { path = f.path, filename = f.filename, type = f.type } end
    if #list == 0 then return end
    local q = Notes.enqueue(plugin, { op = "attach", name = memo.name, drawings = list })
    Notes.showDrawingNow(q)
    memo.attachments = memo.attachments or {}
    for _i, a in ipairs(Notes.queuedAttachments(q)) do table.insert(memo.attachments, a) end
    Log.info("notes:", #list, "photo(s) from Immich added to a note")
    Notes.sendSoon(plugin)
end

--- An attachment the note's page shows as a picture in its gallery (as
--- Memos' web app shows a note's attached pictures): a picture, not a
--- drawing, not a link.
function Notes.isGalleryPhoto(a)
    return type(a) == "table" and tostring(a.type):match("^image/") ~= nil and not Notes.isDrawing(a) and not a.link
end

--- Note `m`'s attachments that aren't in its text (as Memos' web app leaves
--- out of the attachments under a note the ones its text shows:
--- filterInlineManagedAttachments). A picture in the text was shown again
--- under it (the owner, 2026-11-17).
function Notes.attachmentsBelow(m)
    local inline = {}
    for _i, l in ipairs(Sticky.lines(m and m.content)) do
        local uid = l.kind == "image" and tostring(l.src):match("/file/attachments/([^/%?]+)")
        if uid then inline[uid] = true end
    end
    local out = {}
    for _i, a in ipairs(m and m.attachments or {}) do
        if not inline[tostring(a.name):match("attachments/(.+)$") or ""] then out[#out + 1] = a end
    end
    return out
end

--- The gallery's columns on a page `inner` wide: 3 on a big screen, else 2.
function Notes.galleryColumns(inner) return inner >= S(560) and 3 or 2 end

--- Note `m`'s photos: its attachments that are pictures but not drawings
--- (in its text or not; not ones still waiting to be sent).
function Notes.photos(m)
    local out = {}
    for _i, a in ipairs(m and m.attachments or {}) do
        if tostring(a.type):match("^image/") and not Notes.isDrawing(a) and not tostring(a.name):match("^attachments/local%-") then
            out[#out + 1] = a
        end
    end
    return out
end

--- Attachments (names) taken off note `memo` (nil: a new note, or none):
--- queued to be deleted in Memos, and gone from the note here at once.
function Notes.dropAttachments(plugin, memo, names)
    if not names or #names == 0 then return end
    for _i, name in ipairs(names) do
        Notes.enqueue(plugin, { op = "undraw", name = memo and memo.name or nil, attachment = name })
        for i, a in ipairs(memo and memo.attachments or {}) do
            if a.name == name then table.remove(memo.attachments, i); break end
        end
    end
    Log.info("notes:", #names, "photo(s) taken off a note")
    Notes.sendSoon(plugin)
end

--- Copies a queued note's drawings to where the board finds the note's pictures.
function Notes.showDrawingNow(q)
    local list = Memos.queuedDrawings(q)
    for k, att in ipairs(Notes.queuedAttachments(q)) do
        local src = list[k] and io.open(list[k].path, "rb")
        if src then
            local data = src:read("*a")
            src:close()
            local dst = io.open(Memos.filePath(att), "wb")
            if dst then dst:write(data); dst:close() end
        end
    end
end

--- Drawings changed in a note already in Memos (`list`: { att, path,
--- filename } drawn or edited, { att, removed = true } taken off; no att: a
--- new one): queued, and shown here at once.
function Notes.saveDrawings(plugin, memo, list)
    for _i, d in ipairs(list or {}) do
        if d.removed then
            if d.att then
                Notes.enqueue(plugin, { op = "undraw", name = memo.name, attachment = d.att.name, original = d.att.filename })
                for i, a in ipairs(memo.attachments or {}) do
                    if a.name == d.att.name then table.remove(memo.attachments, i); break end
                end
                Log.info("notes: a drawing taken off a note")
            end
        elseif d.att then
            Notes.enqueue(plugin, { op = "redraw", name = memo.name, attachment = d.att.name, original = d.att.filename,
                drawing = { path = d.path, filename = d.filename } })
            local src = io.open(d.path, "rb")
            local data = src and src:read("*a")
            if src then src:close() end
            local dst = data and io.open(Memos.filePath(d.att), "wb")
            if dst then dst:write(data); dst:close() end
            Notes.pic_sizes[Memos.filePath(d.att)] = nil
            Log.info("notes: a drawing edited")
        else
            local q = Notes.enqueue(plugin, { op = "attach", name = memo.name,
                drawing = { path = d.path, filename = d.filename } })
            Notes.showDrawingNow(q)
            memo.attachments = memo.attachments or {}
            table.insert(memo.attachments, Notes.queuedAttachments(q)[1])
            Log.info("notes: a drawing added to a note")
        end
    end
    -- the pages in their order, in Memos (which lists them newest first) and here
    if type(list) == "table" and type(list.order) == "table" and #list.order > 1 then
        Notes.enqueue(plugin, { op = "order", name = memo.name, order = list.order })
        local names = Memos.drawingOrder(memo.attachments, list.order)
        if names then
            local by = {}
            for _i, a in ipairs(memo.attachments) do by[a.name] = a end
            local sorted = {}
            for i, n in ipairs(names) do sorted[i] = by[n] end
            memo.attachments = sorted
        end
    end
    if Notes.dropImages then pcall(Notes.dropImages, true) end
    Notes.sendSoon(plugin)
end

--- Draw in a new note: touch Kindles, Memos over Wi-Fi (the sync page
--- doesn't send drawings).
function Notes.canDraw(plugin)
    if require("gzreader_net").usb then return false end
    return Touch.on() and not Touch.keys() and Notes.client(plugin):isConnected()
end

--- Draw (the Notes tab's button): a new note that opens on a page to draw
--- on (Done goes to its text, Save sends it). Drawings need Memos over Wi‑Fi.
function Notes.draw(plugin)
    if not Notes.canDraw(plugin) then
        return info(require("gzreader_net").usb and _("Drawings go to Memos over Wi‑Fi, not through the computer.")
            or _("Drawing needs Memos connected."), 3)
    end
    return Notes.edit(plugin, nil, { draw = true })
end

function Notes.tagsIn(content)
    local tags, seen = {}, {}
    for tag in ((" " .. (content or "")):gmatch("[%s%(]#([%w_%-/\128-\255]+)")) do
        if not seen[tag] then seen[tag] = true; tags[#tags + 1] = tag end
    end
    return tags
end

--- Queue a change (sent now when possible).
function Notes.enqueue(plugin, q)
    local store = plugin.store.memos
    store.queue = store.queue or {}
    store.seq = (store.seq or 0) + 1
    q.id, q.at = "q" .. store.seq, os.time()
    -- one pending edit per note is enough
    if q.op == "update" then
        for i = #store.queue, 1, -1 do
            if store.queue[i].op == "update" and store.queue[i].name == q.name then table.remove(store.queue, i) end
        end
    end
    table.insert(store.queue, q)
    plugin:save()
    return q
end

--- Send queued changes, then fetch the notes for the current filter.
--- on_done(ok, err) on the screen's thread. opts.send_only: send the queue
--- and stop (a quick note while reading: the board isn't loaded, so there's
--- nothing to show the list in; the next time the tab opens it syncs).
function Notes.refresh(plugin, on_done, opts)
    -- (syncing through a computer: the notes come with the next sync)
    if require("gzreader_net").usb then return on_done and on_done(false, "usb") end
    local client = Notes.client(plugin)
    if not client:isConnected() then return on_done and on_done(false, "not_connected") end
    if Notes.refreshing then
        -- (one at a time. A filter chosen meanwhile is asked for when this one is back:
        -- its answer isn't shown as the new filter's notes)
        if not (opts and opts.send_only) then Notes.refresh_again = { on_done = on_done, opts = opts } end
        return
    end
    Notes.refreshing = true
    -- another refresh asked for while this one ran: now
    local function andThen(ok, err, stale)
        local again = Notes.refresh_again
        Notes.refresh_again = nil
        if stale and not again then again = { on_done = on_done } end
        if not again then return end
        if stale then return Notes.refresh(plugin, again.on_done, again.opts) end
        if again.on_done then again.on_done(ok, err) end -- (the same notes: this answer is its too)
    end
    local Async = require("gzreader_async")
    local store = plugin.store.memos
    local function fetch()
        local query = Notes.query(plugin)
        local keep = Notes.prefs(plugin).keep
        local order = Notes.orderBy(plugin)
        Async.run(client, function(c) return c:listAll(query, keep, order) end, function(res, err)
            Notes.refreshing = false
            local stale = Notes.query(plugin) ~= query or Notes.orderBy(plugin) ~= order
            if not res then
                Log.warn("notes: refresh failed:", tostring(err))
                Notes.last_error = err
                if on_done and not stale then on_done(false, err) end
                return andThen(false, err, stale)
            end
            Notes.last_error = nil
            if res.prefix and res.prefix ~= store.prefix then store.prefix = res.prefix; plugin:save() end
            if type(res.tags) == "table" then
                store.tag_counts = res.tags
                plugin:save()
            elseif not Notes.cel() then
                -- (a Memos that doesn't say: counted from all the notes it sent, and kept)
                store.tag_counts = Notes.countTags(res.memos)
                plugin:save()
            end
            if type(res.spaces) == "table" then store.spaces = res.spaces; plugin:save() end
            if type(res.tag_colors) == "table" then store.tag_colors = res.tag_colors; Notes.tag_colors = res.tag_colors; plugin:save() end
            -- (false: this Memos has no journaling mode, the defaults again; nil: no answer, as it was)
            if res.journal ~= nil and (res.journal or nil) ~= store.journal then store.journal = res.journal or nil; plugin:save() end
            if type(res.ai) == "table" then
                local was = store.ai_features or {}
                if was.semantic_search ~= res.ai.semantic_search or was.tag_suggestions ~= res.ai.tag_suggestions then
                    store.ai_features = res.ai
                    plugin:save()
                    Log.info("notes: Memos' AI search", res.ai.semantic_search and "on" or "off", "· tag suggestions", res.ai.tag_suggestions and "on" or "off")
                end
            end
            if stale then
                -- (the filter changed while Memos answered: these aren't its notes)
                Log.info("notes: an answer for another filter, asking again")
                return andThen(true, nil, true)
            end
            Notes.notes = res.memos
            Notes.from_cache = false -- (Memos' answer for this filter)
            Notes.applyQueue(plugin)
            if not Notes.cel() then Memos.saveCache({ notes = res.memos, at = os.time() }) end
            Notes.cached_at = os.time()
            Log.info("notes: refreshed", #res.memos)
            Notes.last_sync = os.time()
            Notes.prefetchPictures(plugin)
            if on_done then on_done(true) end
            andThen(true)
        end, "notes: list")
    end
    if store.queue and #store.queue > 0 then
        local queue = store.queue
        -- drawings to send: Wi-Fi power saving off until they're done (gzreader_wifips.lua)
        local uploads = false
        for _i, q in ipairs(queue) do
            if q.op == "redraw" or #Memos.queuedDrawings(q) > 0 then uploads = true break end
        end
        if uploads then pcall(function() require("gzreader_wifips").hold("memos-upload") end) end
        Async.run(client, function(c) return c:flush(queue) end, function(res)
            if uploads then pcall(function() require("gzreader_wifips").release("memos-upload") end) end
            if type(res) == "table" then
                if res.prefix and res.prefix ~= store.prefix then store.prefix = res.prefix end
                local gone = {}
                for _i, id in ipairs(res.done or {}) do gone[id] = true end
                local left = {}
                for _i, q in ipairs(store.queue or {}) do
                    if not gone[q.id] then
                        Memos.resolveUpload(q, res.uploaded)
                        -- a note made whose drawings didn't all go: send only those left next time
                        local made = type(res.attached) == "table" and res.attached[q.id]
                        if made then q.op, q.name = "attach", made end
                        local sent = type(res.sent) == "table" and tonumber(res.sent[q.id])
                        if sent and sent > 0 then
                            local list = Memos.queuedDrawings(q)
                            for k = 1, sent do if list[k] and list[k].path then os.remove(list[k].path) end end
                            local rest = {}
                            for k = sent + 1, #list do rest[#rest + 1] = list[k] end
                            q.drawings, q.drawing = rest, nil
                        end
                        left[#left + 1] = q
                    else
                        -- (in Memos now; the board shows them from there)
                        for _k, d in ipairs(Memos.queuedDrawings(q)) do if d.path then os.remove(d.path) end end
                    end
                end
                store.queue = left
                -- notes whose drawings went but aren't in order yet: only that, next time
                for _i, q in ipairs(queue) do
                    local name = gone[q.id] and type(res.reorder) == "table" and res.reorder[q.id]
                    if name and q.order then Notes.enqueue(plugin, { op = "order", name = name, order = q.order }) end
                end
                plugin:save()
                if res.err then Log.warn("notes: queued changes:", tostring(res.err), #left, "left") end
            end
            if opts and opts.send_only then
                Notes.refreshing = false
                Notes.last_sync = nil -- (the board fetches the list when it next opens)
                local sent = type(res) == "table" and not res.err
                if on_done then on_done(sent, not sent and (type(res) == "table" and res.err or "failed") or nil) end
                return andThen(true, nil, Notes.refresh_again ~= nil)
            end
            fetch()
        end, "notes: send changes")
    elseif opts and opts.send_only then
        Notes.refreshing = false
        if on_done then on_done(true) end
        andThen(true, nil, Notes.refresh_again ~= nil)
    else
        fetch()
    end
end

local function describe(err)
    if err == "unauthorized" then return _("Memos didn't accept the access token. Connect again with a new one (Connection → Connect again).") end
    if err == "unreachable" then return _("Couldn't reach Memos. Check Wi-Fi and the address.") end
    if err == "not_connected" then return _("Not connected to Memos.") end
    if err == "usb" then return _("Notes come from Memos through your computer: they're brought and sent with each sync (Menu → Sync with computer).") end
    if err == "timeout" then return _("Memos took too long to answer.") end
    return T(_("Memos answered: %1"), tostring(err))
end
Notes.describe = describe

---------------------------------------------------------------- the board

-- A note on the board: the whole note, the same size as the others
-- (compact), or `part` of it as long as it needs (full: lines from…to of
-- its text, its pictures, its tags and place; gzreader_notelayout.lua).
local StickyItem = InputContainer:extend{ entry = nil, menu = nil, dimen = nil, shortcut = nil, look = nil, focused = false,
    part = nil, size = nil }

function StickyItem:init()
    self.ges_events = {
        TapSelect = { GestureRange:new{ ges = "tap", range = self.dimen } },
        HoldSelect = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
    self:draw()
end

Notes._StickyItem = StickyItem -- (tests)

local PAD = 8 -- (scaled) inside a note's frame
local HEAD_H, HEAD_GAP, GAP = 24, 6, 4 -- (scaled) the date line, under it, between the rest

--- A note's width in a `cell_w` wide place on the board (room for its
--- shadow, tape and tilt; at least as much as the board before views had).
function Notes.noteWidth(cell_w)
    local w = math.floor(cell_w * 0.88)
    if cell_w - w < S(36) then w = cell_w - S(36) end
    return math.max(S(60), w)
end

--- The mood a note's tags record (a journal entry or check-in), as the web
--- shows it beside the note's time: its step, or nil.
function Notes.moodOf(m)
    local prefix = Notes._mood_prefix
    return require("gzreader_journal").valenceFromTags(m and m.tags, prefix or "mood/")
end

--- The face for a note's mood (Notes.moodOf), `size` square, or nil.
function Notes.moodFace(m, size)
    local v = Notes.moodOf(m)
    return v and require("gzreader_moodface").widget{ valence = v, size = size } or nil
end

--- A code block on a note's page (Sticky.page's "code"), as the web shows
--- one: a light grey box with rounded corners, its language small at the
--- top, the text as written in a fixed-width face.
function Notes.codeBox(item, width)
    local pad = S(8)
    local col = VerticalGroup:new{ align = "left" }
    if item.lang and item.lang ~= "" then
        col[#col + 1] = TextWidget:new{ text = item.lang, face = Font:getFace("cfont", 12), fgcolor = Blitbuffer.COLOR_DARK_GRAY }
        col[#col + 1] = VerticalSpan:new{ width = S(2) }
    end
    col[#col + 1] = TextBoxWidget:new{ text = item.text or "", face = Font:getFace("smallinfont", 15),
        width = width - 2 * pad - 2 * Size.border.thin, bgcolor = Blitbuffer.Color8(0xEE) }
    return FrameContainer:new{ background = Blitbuffer.Color8(0xEE), color = Blitbuffer.Color8(0xCC),
        bordersize = Size.border.thin, radius = S(6), padding = pad, margin = 0, width = width, col }
end

--- A tag's colour (Memos' Settings → Tags: the first name or pattern that
--- matches it, anchored as Memos does), "#rrggbb", or nil. Patterns are
--- regular expressions; the simple ones Memos' settings use (a name, "work/.*")
--- are read here, anything fancier only as a name.
function Notes.tagColor(tag, colors)
    colors = colors or Notes.tag_colors
    if type(colors) ~= "table" or type(tag) ~= "string" then return nil end
    for _i, c in ipairs(colors) do
        local p = c.pattern
        if p == tag then return c.color end
        if type(p) == "string" and p:match("^[%w_/%-%.%*]+$") then
            local lua = "^" .. p:gsub("%-", "%%-") .. "$"
            local ok, hit = pcall(string.match, tag, lua)
            if ok and hit then return c.color end
        end
    end
    return nil
end

--- A colour screen: a tag chip's background, its tag's colour made light
--- (black words stay easy to read on it), or nil.
function Notes.tagTint(tag)
    local hex = require("gzreader_colour").enabled() and Notes.tagColor(tag)
    if not hex then return nil end
    local function light(v) return math.floor(255 - 0.45 * (255 - v) + 0.5) end
    return Blitbuffer.ColorRGB32(light(tonumber(hex:sub(2, 3), 16)), light(tonumber(hex:sub(4, 5), 16)), light(tonumber(hex:sub(6, 7), 16)), 0xFF)
end

--- A note's tags as the web shows them in a note: light grey chips with
--- rounded corners, as many on a line as fit `width` (on a colour screen, in
--- each tag's own colour from Memos, as the web shows them).
function Notes.tagChips(tags, width, face)
    local group = VerticalGroup:new{ align = "left" }
    local gap = S(6)
    local row, used
    local colour = require("gzreader_colour").enabled()
    for _i, t in ipairs(tags or {}) do
        local bg, fg = Blitbuffer.Color8(0xE6), nil
        local hex = colour and Notes.tagColor(t)
        if hex then
            local r, g, b = tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16)
            bg = Blitbuffer.ColorRGB32(r, g, b, 0xFF)
            -- (light words on a dark colour)
            if 0.299 * r + 0.587 * g + 0.114 * b < 140 then fg = Blitbuffer.COLOR_WHITE end
        end
        local chip = FrameContainer:new{ background = bg, bordersize = 0, radius = S(5),
            padding = 0, padding_left = S(6), padding_right = S(6), padding_top = S(1), padding_bottom = S(2), margin = 0,
            TextWidget:new{ text = "#" .. t, face = face, max_width = width - S(12), fgcolor = fg } }
        local w = chip:getSize().w
        if not row or used + gap + w > width then
            if row then group[#group + 1] = VerticalSpan:new{ width = gap } end
            row, used = HorizontalGroup:new{ align = "center" }, 0
            group[#group + 1] = row
        else
            row[#row + 1] = HorizontalSpan:new{ width = gap }
            used = used + gap
        end
        row[#row + 1] = chip
        used = used + w
    end
    return group
end

--- The date line: letter key, date (and "not sent yet", "continued"), the
--- mood's face (as the web shows it beside the time), pin.
--- A #flashcards note on the board (gzreader_flashdeck.lua): the deck, or nil.
-- (kept by the note's text: the board asks at every draw, and a big deck takes a while to read)
Notes.decks_seen = Sticky.keep(200)
function Notes.deckOf(m)
    local ok, Deck = pcall(require, "gzreader_flashdeck")
    if not ok or type(m) ~= "table" then return nil, nil end
    -- (the tag is in the note's text: most notes are passed by at once)
    if not tostring(m.content or ""):lower():find("#flashcards", 1, true) then return nil, Deck end
    local key = tostring(m.content or "") .. "\0" .. table.concat(type(m.tags) == "table" and m.tags or {}, " ")
    local d = Notes.decks_seen.get(key)
    if d == nil then
        d = Deck.of(m) or false
        Notes.decks_seen.set(key, d)
    end
    return d or nil, Deck
end

--- What a sticky note says: its text made plain, or for a flashcard deck its name, how
--- many cards and its questions (Deck.stickyText; `skip`: the first, drawn as a card).
function Notes.previewText(m, skip)
    local d, Deck = Notes.deckOf(m)
    if d then return Deck.stickyText(d, m.name and Deck.keptResults(m.name) or nil, skip) end
    return Sticky.preview(m.content)
end

--- What a deck's sticky shows beyond its text (its last quiz): part of the keys its
--- picture and measure are kept under. "" for any other note.
function Notes.deckSig(m)
    local d, Deck = Notes.deckOf(m)
    if not d or not m.name then return "" end
    local last = Deck.keptResults(m.name)[1]
    return last and (last.right .. "/" .. last.total .. "@" .. tostring(last.at)) or "-"
end

local function noteHead(m, inner_w, shortcut, continued)
    local sc = shortcut and Menu.getItemShortCutIcon(nil, Geom:new{ w = S(24), h = S(24) }, shortcut, "square")
    local when = Sticky.when(m.created)
    if m.pending then when = when .. " \u{2022} " .. _("not sent yet") end
    if continued then when = when .. " \u{2022} " .. _("continued") end
    return OverlapGroup:new{
        dimen = Geom:new{ w = inner_w, h = S(HEAD_H) },
        LeftContainer:new{ dimen = Geom:new{ w = inner_w, h = S(HEAD_H) },
            HorizontalGroup:new{ align = "center", sc or HorizontalSpan:new{ width = 0 }, HorizontalSpan:new{ width = sc and S(6) or 0 },
                TextWidget:new{ text = when, face = Sticky.hand(15), fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = inner_w - S(76) },
                HorizontalSpan:new{ width = Notes.moodOf(m) and S(6) or 0 },
                Notes.moodFace(m, math.min(S(20), S(HEAD_H))) or HorizontalSpan:new{ width = 0 } } },
        RightContainer:new{ dimen = Geom:new{ w = inner_w, h = S(HEAD_H) },
            m.pinned and TextWidget:new{ text = Sticky.ICONS.pin, face = Sticky.iconFace(15) } or HorizontalSpan:new{ width = 0 } },
    }
end

--- The note's tags (a line, or nil) and its place and attachment count (a row).
local function noteFoot(m, inner_w)
    local foot_bits = HorizontalGroup:new{ align = "center" }
    if m.place then
        foot_bits[#foot_bits + 1] = TextWidget:new{ text = Sticky.ICONS.place .. " ", face = Sticky.iconFace(13) }
        foot_bits[#foot_bits + 1] = TextWidget:new{ text = m.place, face = Font:getFace("cfont", 13), max_width = math.floor(inner_w * 0.6) }
    end
    if #(m.attachments or {}) > 0 then
        foot_bits[#foot_bits + 1] = HorizontalSpan:new{ width = S(10) }
        foot_bits[#foot_bits + 1] = TextWidget:new{ text = Sticky.ICONS.attach .. " ", face = Sticky.iconFace(13) }
        foot_bits[#foot_bits + 1] = TextWidget:new{ text = tostring(#m.attachments), face = Font:getFace("cfont", 13) }
    end
    local tags = {}
    for _i, t in ipairs(m.tags or {}) do tags[#tags + 1] = "#" .. t end
    local tag_line = #tags > 0 and TextWidget:new{ text = table.concat(tags, "  "), face = Sticky.hand(16), bold = true, max_width = inner_w }
    return tag_line or nil, #foot_bits > 0 and foot_bits or nil
end

---------------------------------------------------------------- kept note images

-- A note drawn on the board is an image (painted, shadowed, tilted: most of
-- the time the board takes). Each is kept under what it shows, so drawing
-- the board again (the tab opened again, a sync that changed nothing, a
-- page back) paints only the notes that changed. Images not on the board's
-- last page are let go when it's drawn; the last page's stay while the tab
-- is closed, except on a Kindle with little memory (the 2 and DX).
Notes.images = {}   -- key → { bb, gen }
Notes.image_gen = 0 -- the board's draws

--- Note `m` as StickyItem `item` shows it: everything its image depends on.
function Notes.imageKey(item, m)
    local tags = table.concat(m.tags or {}, " ")
    local part, size = item.part, item.size
    local pic = "" -- compact: its picture, if it's on the Kindle yet
    if not part then
        local att = Notes.pictureAttachments(m)[1]
        pic = att and (lfs.attributes(Memos.filePath(att), "mode") == "file" and "p" or "-") or ""
    end
    local look = item.look or {}
    return table.concat({ tostring(m.content), tostring(m.pinned), tostring(m.pending), Sticky.when(m.created),
        tags, tostring(m.place), #(m.attachments or {}), pic, tostring(item.shortcut), tostring(look.angle),
        tostring(look.shade), tostring(look.tape), require("gzreader_colour").enabled() and "c" or "g",
        tostring(item.focused), item.dimen.w, item.dimen.h, tostring(item.full_h),
        part and (part.from .. "-" .. part.to .. "-" .. part.h) or "", size and size.sig or "", Notes.deckSig(m) }, "\0")
end

-- Images let go of (Notes.dropImages(true)) while the board on the screen still showed its notes from them:
-- freed once that board has been drawn again, or closed (Notes.dropRetired).
Notes.retired = {}

--- After a draw of the board: let go of the images it no longer shows. `all`: every one (a drawing changed, so
--- the notes are painted anew; the tab closed on a Kindle with little memory).
--- With `all` while the board is open, its notes are still made of these images until it's drawn again: freed
--- under it, the screen's next repaint read freed memory. That was the Scribe Colorsoft's crash at Done on a
--- planner opened from the board (2026-12-14, 2026-12-21): a colour note's image is over a megabyte, which is
--- handed back to the system when freed, so reading it again was a segmentation fault; a grey one is small enough
--- to stay readable. So they're set aside here and freed once the board no longer shows them.
function Notes.dropImages(all)
    local shown = all and Notes.board ~= nil and not Notes.board._gz_closed
    for key, kept in pairs(Notes.images) do
        if all or kept.gen ~= Notes.image_gen then
            if shown then Notes.retired[#Notes.retired + 1] = kept.bb else kept.bb:free() end
            Notes.images[key] = nil
        end
    end
    -- (after a draw: the board's notes are new ones, made of the images kept now)
    if not all then Notes.dropRetired() end
end

--- Frees the images set aside while the board showed them: it has been drawn again, or closed.
function Notes.dropRetired()
    local list = Notes.retired
    if #list == 0 then return 0 end
    Notes.retired = {}
    for _i, bb in ipairs(list) do bb:free() end
    return #list
end

Notes.heights = {} -- what a note's paper measures in the columns: key → its height (kept while GZreader runs)

--- Everything a note's height in the columns depends on.
function Notes.heightKey(m, w, full_h)
    local att = Notes.pictureAttachments(m)[1]
    local pic = att and (lfs.attributes(Memos.filePath(att), "mode") == "file" and "p" or "-") or ""
    return table.concat({ tostring(m.content), table.concat(m.tags or {}, " "), tostring(m.place), tostring(m.pinned), tostring(m.pending),
        #(m.attachments or {}), pic, w, full_h, Notes.deckSig(m) }, "\0")
end

--- How tall note `m`'s paper is in a column `w` wide where a full card is `full_h` (its place's
--- height): laid out once as the board draws it (its words, its picture) and kept.
function Notes.paperHeight(board, m, w, full_h)
    local key = Notes.heightKey(m, w, full_h)
    local h = Notes.heights[key]
    if not h then
        local probe = { menu = board, look = Sticky.look(1), full_h = full_h, dimen = { w = w, h = full_h }, measure = true }
        local ok, frame, _, note_h = pcall(StickyItem.compactNote, probe, m, w, full_h)
        h = ok and tonumber(note_h) or math.floor(full_h * 0.86)
        if ok and frame and frame.free then frame:free() end
        Notes.heights[key] = h
    end
    return h
end

function StickyItem:draw()
    local w, h = self.dimen.w, self.dimen.h
    local m = self.entry.memo
    self.img = nil -- (Notes.images has it)
    if not m then -- "No notes" and the like
        self[1] = CenterContainer:new{ dimen = Geom:new{ w = w, h = h },
            TextBoxWidget:new{ text = self.entry.text, face = Sticky.hand(20), width = w - S(20), alignment = "center" } }
        return
    end
    -- (a note of the page being drawn: its pictures are what the tab shows now, see Notes.boardFiles)
    if Notes.filling then Notes.noteFiles(m, self.part ~= nil, Notes.filling) end
    local key = Notes.imageKey(self, m)
    local kept = Notes.images[key]
    if kept then
        kept.gen = Notes.image_gen
        if not self.part then Notes.picture(self.menu.plugin, m, 0, 0, true, true) end -- (fetch it if it's missing)
    else
        local frame, note_w, note_h
        if self.part then
            frame, note_w, note_h = self:fullNote(m)
        else
            frame, note_w, note_h = self:compactNote(m, w, h)
        end
        kept = { bb = Sticky.image(frame, note_w, note_h, self.look, self.focused), gen = Notes.image_gen, note_h = note_h }
        frame:free()
        Notes.images[key] = kept
    end
    self.img = kept.bb
    local img_h = not self.part and not self.full_h and kept.note_h and type(self.img.getHeight) == "function" and self.img:getHeight() or nil
    if not img_h then
        self[1] = CenterContainer:new{ dimen = Geom:new{ w = w, h = h },
            ImageWidget:new{ image = self.img, image_disposable = false } }
    else
        -- (in the middle across; down from where a full card's top is, so short notes line up with tall ones)
        self[1] = VerticalGroup:new{ align = "center",
            VerticalSpan:new{ width = Notes.noteTop(h, img_h, kept.note_h, math.floor(h * 0.86)) },
            CenterContainer:new{ dimen = Geom:new{ w = w, h = img_h }, ImageWidget:new{ image = self.img, image_disposable = false } } }
    end
end

Notes.SHORT_MIN = 26 -- (scaled) a short note's words get at least this much room: a line
Notes.LONG_START = 800 -- a long note's words: this much laid out first (StickyItem:compactNote)

--- The first `n` bytes of `s`, or a few less: never inside a character.
function Notes.textStart(s, n)
    if #s <= n then return s end
    local i = n + 1
    while i > 1 and s:byte(i) >= 0x80 and s:byte(i) < 0xC0 do i = i - 1 end
    return s:sub(1, i - 1)
end

--- How much room a note's words get (pure): what they need (`natural`), at least `min` (a line),
--- at most `room` (the card's: a long note is cut off there).
function Notes.fitText(natural, room, min)
    return math.max(math.min(natural, room), math.min(room, min or 0))
end

--- Where a note's picture starts down its place on the board (pure), so that a short note sits where
--- the top of a full card would: `cell_h` the place's height, `img_h` the picture's, `note_h` the
--- note's paper in it, `full_h` a full card's paper.
function Notes.noteTop(cell_h, img_h, note_h, full_h)
    return math.max(0, math.floor((cell_h - (img_h + math.max(0, full_h - note_h))) / 2))
end

--- Compact: the whole note in a cell of the grid, cut off where it ends; a short one only as tall
--- as its words.
function StickyItem:compactNote(m, w, h)
    -- (in the columns the place is the note's own height: a full card's is self.full_h)
    local note_w, note_h = Notes.noteWidth(w), math.floor((self.full_h or h) * 0.86)
    local paper = Sticky.paper(self.look)
    local pad = S(PAD)
    local inner_w = note_w - 2 * pad - 2 * Size.border.thin
    local head = noteHead(m, inner_w, self.shortcut)
    local tag_line, foot_bits = noteFoot(m, inner_w)
    -- the text gets what's left of the note
    local body_h = note_h - 2 * pad - 2 * Size.border.thin - head:getSize().h - S(HEAD_GAP) - S(GAP)
        - (tag_line and tag_line:getSize().h or 0) - (foot_bits and foot_bits:getSize().h or 0)
    local content = VerticalGroup:new{ align = "left", head, VerticalSpan:new{ width = S(HEAD_GAP) } }
    local drawing = Notes.pictureAttachments(m)[1]
    if Notes.isDrawing(drawing) then
        -- a drawing: its heading, if it has one, then the drawing as big as fits
        -- (the rest of its text is on the note's page)
        local heading = Notes.headingAndRest(m.content)
        if heading then
            local hw = TextBoxWidget:new{ text = heading, face = Sticky.hand(21), bold = true, width = inner_w, bgcolor = paper }
            local cap = math.floor(body_h * 0.3)
            if hw:getSize().h > cap then -- (a long heading: cut off)
                hw:free()
                hw = TextBoxWidget:new{ text = heading, face = Sticky.hand(21), bold = true, width = inner_w, height = cap,
                    height_adjust = true, height_overflow_show_ellipsis = true, bgcolor = paper }
            end
            content[#content + 1] = hw
            content[#content + 1] = VerticalSpan:new{ width = S(GAP) }
        end
        -- the drawing: all the room left (measured: what's on the note so far, and its tags and footer)
        local used = S(GAP) + (tag_line and tag_line:getSize().h or 0) + (foot_bits and foot_bits:getSize().h or 0)
        for _i, part in ipairs(content) do used = used + part:getSize().h end
        local room = note_h - 2 * pad - 2 * Size.border.thin - used
        local pic
        if self.measure then -- (only measured: the drawing's size from its file, nothing fetched)
            local path = Memos.filePath(drawing)
            pic = lfs.attributes(path, "mode") == "file" and Notes.pictureRoom(path, inner_w - 2 * Size.border.thin,
                math.max(S(30), room - 2 * Size.border.thin), Notes.DRAWING_GROW) or nil
        end
        pic = pic or not self.measure and Notes.drawingWidget(self.menu.plugin, drawing, inner_w - 2 * Size.border.thin,
            math.max(S(30), room - 2 * Size.border.thin), Notes.redrawBoard) or nil
        if pic then
            content[#content + 1] = pic
            -- (in the columns: no taller than its drawing)
            local spare = room - pic:getSize().h
            if self.full_h and spare > 0 then note_h = note_h - spare end
        end
    elseif Notes.deckOf(m) then
        -- a flashcard deck: a little stack of index cards with the deck's name on it, how many
        -- and your last quiz (not the Markdown of its folded sections); its questions under
        -- it when there's room
        local d, Deck = Notes.deckOf(m)
        local results = m.name and Deck.keptResults(m.name) or nil
        local card_h = math.min(S(110), body_h)
        local ok_card, card = pcall(Deck.miniCard, d, inner_w, card_h, results)
        if ok_card and card and card_h >= S(40) then
            content[#content + 1] = card
            local left = body_h - card_h - S(GAP)
            if left >= S(26) then
                content[#content + 1] = VerticalSpan:new{ width = S(GAP) }
                content[#content + 1] = TextBoxWidget:new{ text = Deck.stickyText(d, nil, 0, true), face = Sticky.hand(19),
                    width = inner_w, height = left, height_adjust = false, height_overflow_show_ellipsis = true, bgcolor = paper }
            end
        else
            content[#content + 1] = TextBoxWidget:new{ text = Notes.previewText(m), face = Sticky.hand(19),
                width = inner_w, height = math.max(S(20), body_h), height_adjust = false, height_overflow_show_ellipsis = true, bgcolor = paper }
        end
    else
        local pic
        if self.measure then -- (only measured: the picture's size from its file, nothing fetched)
            local att = Notes.pictureAttachments(m)[1]
            local path = att and Memos.filePath(att)
            pic = path and lfs.attributes(path, "mode") == "file" and Notes.pictureRoom(path, inner_w, math.floor(body_h * 0.55)) or nil
        else
            pic = Notes.picture(self.menu.plugin, m, inner_w, math.floor(body_h * 0.55), true)
        end
        local text_h = pic and (body_h - pic:getSize().h - S(GAP)) or body_h
        -- a short note is only as tall as its words (the owner, 2026-12-16: a line of text had a whole
        -- empty card under it); a long one fills the card, as before, and is cut off where it ends
        local preview = Sticky.preview(m.content)
        -- a long note: its start laid out first. Its lines but the last are the whole note's, so when
        -- they're taller than the room the whole is too: a full card, and the lines it shows (and its
        -- "…") are the same from the start alone. (All of a long note was laid out, twice.)
        local words
        if #preview > Notes.LONG_START then
            local start_text = Notes.textStart(preview, Notes.LONG_START)
            local start = TextBoxWidget:new{ text = start_text, face = Sticky.hand(19), width = inner_w, bgcolor = paper }
            local sh = start:getSize().h
            if sh - (tonumber(start.line_height_px) or sh) > text_h then
                words, preview = start, start_text
            else
                start:free()
            end
        end
        words = words or TextBoxWidget:new{ text = preview, face = Sticky.hand(19), width = inner_w, bgcolor = paper }
        local fit_h = Notes.fitText(words:getSize().h, text_h, S(Notes.SHORT_MIN))
        if fit_h < text_h then
            note_h = note_h - (text_h - fit_h)
            content[#content + 1] = words
        elseif self.measure then
            content[#content + 1] = words -- (only measured: a full card; its words cut off aren't laid out a second time)
        else
            words:free()
            content[#content + 1] = TextBoxWidget:new{ text = preview, face = Sticky.hand(19), width = inner_w,
                height = text_h, height_adjust = false, height_overflow_show_ellipsis = true, bgcolor = paper }
        end
        if pic then content[#content + 1] = VerticalSpan:new{ width = S(GAP) }; content[#content + 1] = pic end
    end
    content[#content + 1] = VerticalSpan:new{ width = S(GAP) }
    if tag_line then content[#content + 1] = tag_line end
    if foot_bits then content[#content + 1] = foot_bits end
    local frame = FrameContainer:new{
        width = note_w, height = note_h, padding = pad, margin = 0, bordersize = Size.border.thin,
        background = paper, color = Blitbuffer.COLOR_DARK_GRAY, content,
    }
    return frame, note_w, note_h
end

--- Full: blocks part.from…part.to of the note (Notes.measure): its lines of
--- text, then each picture, then the tags and place. Nothing cut off.
function StickyItem:fullNote(m)
    local size, part = self.size, self.part
    local note_w = size.note_w
    local paper = Sticky.paper(self.look)
    local pad = S(PAD)
    local inner_w = note_w - 2 * pad - 2 * Size.border.thin
    local content = VerticalGroup:new{ align = "left", noteHead(m, inner_w, self.shortcut, part.from > 1),
        VerticalSpan:new{ width = S(HEAD_GAP) } }
    local first_line, n_lines = nil, 0
    for b = part.from, math.min(part.to, size.lines) do
        first_line = first_line or b
        n_lines = n_lines + 1
    end
    if n_lines > 0 then
        content[#content + 1] = TextBoxWidget:new{ text = size.text, face = Sticky.hand(19), width = inner_w,
            height = n_lines * size.line_h, height_adjust = false, virtual_line_num = first_line, bgcolor = paper }
    end
    for b = math.max(part.from, size.lines + 1), part.to do
        local p = size.pics[b - size.lines]
        if p then
            content[#content + 1] = VerticalSpan:new{ width = S(GAP) }
            local bb = Sticky.picture(p.path, p.w, p.h, p.grow) -- (fitted to the room measured: never taller)
            content[#content + 1] = FrameContainer:new{ padding = 0, bordersize = Size.border.thin,
                bb and ImageWidget:new{ image = bb, image_disposable = true } or VerticalSpan:new{ width = p.h } }
        elseif b == size.lines + #size.pics + 1 then -- the tags and place, last
            content[#content + 1] = VerticalSpan:new{ width = S(GAP) }
            local tag_line, foot_bits = noteFoot(m, inner_w)
            if tag_line then content[#content + 1] = tag_line end
            if foot_bits then content[#content + 1] = foot_bits end
        end
    end
    local note_h = part.h - size.slack
    local frame = FrameContainer:new{
        width = note_w, height = note_h, padding = pad, margin = 0, bordersize = Size.border.thin,
        background = paper, color = Blitbuffer.COLOR_DARK_GRAY, content,
    }
    return frame, note_w, note_h
end

function StickyItem:onFocus()
    if not self.focused then self.focused = true; self:draw() end
    return true
end

function StickyItem:onUnfocus()
    if self.focused then self.focused = false; self:draw() end
    return true
end

--- Scrolling: whether a gesture at `ges.pos` is on the notes' window. A row
--- cut off at the bottom (or top) reaches under the tab bar (or the buttons
--- above): painted over there, but its tap area was still there, so taps on
--- the tab bar opened a hidden note instead (owner, 2026-11-16).
function StickyItem:inView(ges)
    local m = self.menu
    local port = m and m._gz_scroll and m._gz_scroll.port
    local pos = ges and ges.pos
    if not port or not pos then return true end
    local d = port.dimen
    return pos.x >= d.x and pos.x < d.x + d.w and pos.y >= d.y and pos.y < d.y + d.h
end

function StickyItem:onTapSelect(_arg, ges)
    if not self:inView(ges) then return false end -- (the tab bar's, or the buttons')
    if self.entry.memo then self.menu:onMenuSelect(self.entry) end
    return true
end

function StickyItem:onHoldSelect(arg, ges) return self:onTapSelect(arg, ges) end

function StickyItem:onCloseWidget()
    self.img = nil -- (kept in Notes.images: let go by Notes.dropImages)
end

--- The pictures of note `m` (attachments): the ones in its text first, in
--- order, then its other picture attachments.
function Notes.pictureAttachments(m)
    local out, seen = {}, {}
    for _i, l in ipairs(Sticky.imageLines(m.content)) do
        local uid = tostring(l.src):match("/file/attachments/([^/%?]+)")
        if uid then
            for _j, a in ipairs(m.attachments or {}) do
                if not seen[a] and tostring(a.name):match("attachments/(.+)$") == uid then
                    seen[a] = true
                    out[#out + 1] = a
                end
            end
        end
    end
    for _i, a in ipairs(m.attachments or {}) do
        if not seen[a] and tostring(a.type):match("^image/") then seen[a] = true; out[#out + 1] = a end
    end
    -- (no pictures, but a PDF, such as a planner: its first page, as a drawing shows)
    if #out == 0 then out[1] = Notes.pdfPreview(m) end
    return out
end

--- A note's PDF's first page as the board shows it, for a note with no
--- pictures (a planner): a stand-in attachment, a drawing's picture named for
--- the PDF, made on the Kindle from the PDF when first asked for
--- (Notes.fetchFile → Notes.makePreview); nil when the note has no PDF.
function Notes.pdfPreview(m)
    local PdfMarkup = require("gzreader_pdfmarkup")
    for _i, a in ipairs(m and m.attachments or {}) do
        if PdfMarkup.isPdf(a) and not a.link and a.name then
            m._gz_preview = (m._gz_preview and m._gz_preview.preview_of == a) and m._gz_preview
                or { name = a.name .. "-preview", filename = tostring(a.filename or "file") .. ".preview.canvas.png",
                    type = "image/png", preview_of = a }
            return m._gz_preview
        end
    end
    return nil
end

Notes.PREVIEW_SIDE = 900 -- a PDF's first page on the board: this long at most

--- Makes the board's picture of PDF preview `pv` (Notes.pdfPreview) from its
--- PDF's first page (the PDF downloaded first when it isn't here), then on_done().
function Notes.makePreview(plugin, pv, on_done)
    local path = Memos.filePath(pv)
    local waiting = Notes.fetching[path]
    if waiting then
        Notes.alsoTell(waiting, on_done)
        return
    end
    local pdf = pv.preview_of
    if lfs.attributes(Memos.filePath(pdf), "mode") ~= "file" then
        return Notes.fetchFile(plugin, pdf, function() Notes.makePreview(plugin, pv, on_done) end)
    end
    waiting = { on_done }
    Notes.fetching[path] = waiting
    UIManager:nextTick(function()
        local PdfMarkup = require("gzreader_pdfmarkup")
        local doc = PdfMarkup.open(Memos.filePath(pdf))
        local ok = doc and doc.render(1, path, Notes.PREVIEW_SIDE)
        if doc then doc.close() end
        Notes.fetching[path] = nil
        if not ok then
            os.remove(path)
            Log.warn("notes: a PDF's first page not drawn for the board")
            return
        end
        for _i, fn in ipairs(waiting) do if fn then fn(path) end end
    end)
end

local function redrawBoard(path) return Notes.arrived(path) end

--- A picture the board asked for is on the Kindle now (`path`: its file; nil: not known which).
---   * For a note on the page: the board is drawn again, once for the pictures that arrive
---     together (Notes.ARRIVE_GAP apart or less), and while more of the page's are on their way
---     only every Notes.ARRIVE_MAX. It was drawn again for each one, at once, as many times as it
---     had been drawn while the picture was coming (Notes.alsoTell): with a dozen pictures on
---     their way that was hundreds of draws, and the tab stopped answering for seconds.
---   * For a note that isn't on the page (drawn ahead; scrolled past): the page stays as it is.
---     Only the notes drawn ahead are gone over again, so that one is painted with its picture.
--- True when the board will be drawn again for it.
Notes.ARRIVE_GAP = 0.3 -- (s)
Notes.ARRIVE_MAX = 2   -- (s)
function Notes.arrived(path)
    local m = Notes.board
    if not m or m._gz_closed then return false end
    if path and m._gz_files and not m._gz_files[path] then
        Notes.drawAhead(m)
        return false
    end
    local wait = Notes.arriving
    if wait and wait.board == m then return true end -- (a draw is already on its way)
    wait = { board = m, rounds = 0 }
    Notes.arriving = wait
    local function draw()
        if Notes.arriving ~= wait then return end
        if Notes.board ~= m or m._gz_closed then
            Notes.arriving = nil
            return
        end
        wait.rounds = wait.rounds + 1
        if wait.rounds * Notes.ARRIVE_GAP < Notes.ARRIVE_MAX then
            -- (more of the page's pictures still coming: drawn once they're here too)
            for coming in pairs(Notes.fetching) do
                if m._gz_files and m._gz_files[coming] then return UIManager:scheduleIn(Notes.ARRIVE_GAP, draw) end
            end
        end
        Notes.arriving = nil
        m:updateItems()
    end
    UIManager:scheduleIn(Notes.ARRIVE_GAP, draw)
    return true
end

--- A picture for note `m` (its first image), shrunk: an ImageWidget or nil.
--- Not on the Kindle yet: fetched in the background, then the view redraws.
--- `fetch_only`: only that (a kept note image without its picture).
function Notes.picture(plugin, m, max_w, max_h, small, fetch_only)
    local att = Notes.pictureAttachments(m)[1]
    if not att then return nil end
    local path = Memos.filePath(att)
    if lfs.attributes(path, "mode") ~= "file" then
        if small then -- on the board: drawn again once the picture is here (Notes.arrived)
            Notes.fetchFile(plugin, att, redrawBoard)
        end
        return nil
    end
    if fetch_only then return nil end
    local bb = Sticky.picture(path, max_w, max_h)
    if not bb then return nil end
    return FrameContainer:new{ padding = 0, bordersize = Size.border.thin, ImageWidget:new{ image = bb, image_disposable = true } }
end

---------------------------------------------------------------- full view: measuring

Notes.pic_sizes = {} -- path → { w, h }

--- Where the small copies of big pictures are kept (gzreader_sticky.lua's
--- Sticky.picture: a photo is shrunk once for a sticky note, not at every draw).
local small_dir
function Notes.smallDir()
    if not small_dir then
        small_dir = Memos.filesDir() .. "-small"
        lfs.mkdir(small_dir)
    end
    return small_dir
end
Sticky.small_dir = Notes.smallDir
Notes.measured = setmetatable({}, { __mode = "k" }) -- note → its measure (Notes.measure)
Notes.PIC_MAX = 0.4 -- full view: a picture at most this much of the page's height

--- Measuring a note only (Notes.paperHeight): room as tall as its picture
--- `path` shrunk to max_w x max_h (`grow`: Sticky.fitSize), in its frame, from
--- the file's size (Notes.picSize: read from its first bytes, kept) instead of
--- the picture decoded and shrunk. nil when the size can't be told.
function Notes.pictureRoom(path, max_w, max_h, grow)
    local pw, ph = Notes.picSize(path)
    if not pw then return nil end
    local w, h = Sticky.fitSize(pw, ph, max_w, max_h, grow)
    local b = Size.border.thin
    return { getSize = function() return Geom:new{ w = w + 2 * b, h = h + 2 * b } end, free = function() end }
end

--- A picture file's width and height: from its first bytes, or (a format
--- that can't be read that way) decoded once.
function Notes.picSize(path)
    local known = Notes.pic_sizes[path]
    if known then return known[1], known[2] end
    local w, h = Sticky.imageSize(path)
    if not w then
        local bb = Sticky.picture(path, math.huge, math.huge)
        if bb then w, h = bb:getWidth(), bb:getHeight(); bb:free() end
    end
    if not (w and h and w > 0 and h > 0) then return nil end
    Notes.pic_sizes[path] = { w, h }
    return w, h
end

local MAX_TILT = 0
for _i, look in ipairs(Sticky.LOOK) do MAX_TILT = math.max(MAX_TILT, math.abs(look.angle or 0)) end

--- The room a full-view note `note_w` wide takes besides its frame: the
--- margin for its shadow and tape, what its tilt adds, and a gap.
function Notes.slack(note_w)
    local m = S(10)
    local a = math.rad(Sticky.tilt(MAX_TILT, note_w, 0))
    return 2 * m + math.ceil((note_w + 2 * m) * math.sin(a)) + S(GAP)
end

--- Full view: note `m` as gzreader_notelayout.lua lays it out, `note_w`
--- wide on a page `page_h` tall: { top, blocks } (a block per line of text,
--- one per picture, the tags and place last) and what drawing needs (its
--- text, line height, pictures). Kept until its text, pictures or size change.
--- Pictures not on the Kindle yet are left out (`missing`: the board fetches
--- those of the notes it shows, then measures them again).
function Notes.measure(m, note_w, page_h)
    local pad = S(PAD)
    local inner_w = note_w - 2 * pad - 2 * Size.border.thin
    local pic_max_h = math.max(S(40), math.floor(page_h * Notes.PIC_MAX))
    local pics, sig, missing = {}, {}, {}
    for _i, a in ipairs(Notes.pictureAttachments(m)) do
        local path = Memos.filePath(a)
        local w, h
        if lfs.attributes(path, "mode") == "file" then
            w, h = Notes.picSize(path)
        else
            missing[#missing + 1] = a
        end
        if w then
            local p = Notes.fitPicture(a, w, h, inner_w, pic_max_h)
            p.path = path
            w, h = p.w, p.h
            pics[#pics + 1] = p
        end
        sig[#sig + 1] = w and (w .. "x" .. h) or "-"
    end
    sig = table.concat(sig, ",") .. "|" .. tostring(m.place) .. "|" .. #(m.attachments or {}) .. "|" .. note_w .. "|" .. page_h
        .. "|" .. Notes.deckSig(m)
    local c = Notes.measured[m]
    if c and c.content == m.content and c.sig == sig then c.missing = missing; return c end
    local text = Notes.previewText(m)
    local lines, line_h = 0, 0
    if text:match("%S") then
        -- one line drawn: the rest only split into lines, to count them
        local tb = TextBoxWidget:new{ text = text, face = Sticky.hand(19), width = inner_w, height = 1 }
        lines, line_h = #(tb.vertical_string_list or {}), tb.line_height_px or 0
        tb:free()
    end
    local tag_line, foot_bits = noteFoot(m, inner_w)
    local tail = S(GAP) + (tag_line and tag_line:getSize().h or 0) + (foot_bits and foot_bits:getSize().h or 0)
    if tag_line then tag_line:free() end
    if foot_bits then foot_bits:free() end
    local blocks = {}
    for i = 1, lines do blocks[i] = line_h end
    for _i, p in ipairs(pics) do blocks[#blocks + 1] = S(GAP) + p.h + 2 * Size.border.thin end
    blocks[#blocks + 1] = tail
    local slack = Notes.slack(note_w)
    c = { content = m.content, sig = sig, text = text, lines = lines, line_h = line_h, pics = pics, note_w = note_w, missing = missing,
        blocks = blocks, slack = slack, top = 2 * pad + 2 * Size.border.thin + S(HEAD_H) + S(HEAD_GAP) + slack }
    Notes.measured[m] = c
    return c
end

-- A sync, a filter or the tab opened again brings the same notes as new
-- tables: a note's measure is also kept under its text, so only notes that
-- changed are laid out again (the Full view measured every kept note anew
-- after each sync). Notes.measure itself still checks the text and what
-- else the measure depends on (its `sig`).
Notes.measured_text = Sticky.keep(600) -- (Settings → Notes keeps 500 at most)

--- `measure(m, note_w, page_h)` with what was measured for the same text
--- before handed to it as note `m`'s own.
function Notes.measureKept(measure, m, note_w, page_h)
    local key = type(m.content) == "string" and m.content or nil
    if key and not Notes.measured[m] then Notes.measured[m] = Notes.measured_text.get(key) end
    local c = measure(m, note_w, page_h)
    if key then Notes.measured_text.set(key, c) end
    return c
end

do
    local measure = Notes.measure
    function Notes.measure(m, note_w, page_h) return Notes.measureKept(measure, m, note_w, page_h) end
end

Notes.fetching = {}

--- What the Notes tab keeps on the Kindle: notes (bytes), attachments (bytes, files).
function Notes.storage()
    local notes = lfs.attributes(Memos.cachePath(), "size") or 0
    local bytes, files = 0, 0
    local dir = Memos.filesDir()
    for name in lfs.dir(dir) do
        if name ~= "." and name ~= ".." then
            local size = lfs.attributes(dir .. "/" .. name, "size")
            if size then bytes, files = bytes + size, files + 1 end
        end
    end
    return notes, bytes, files
end

--- The attachment files note `m` shows on the board, added to `into` ({ [path] = true }): its
--- first picture (a photo, a drawing, a PDF's first page), or every picture (`all`: a note in
--- the full view shows them all).
function Notes.noteFiles(m, all, into)
    local list = Notes.pictureAttachments(m)
    for i = 1, all and #list or math.min(1, #list) do into[Memos.filePath(list[i])] = true end
    return into
end

--- The attachment files the board needs as it stands: the pictures of the notes on its page (as
--- it was drawn last: `_gz_files`) and of the notes it draws ahead (Notes.aheadSpecs).
--- { [path] = true }; empty while there's no board.
function Notes.boardFiles()
    local files = {}
    local m = Notes.board
    if not m or m._gz_closed then return files end
    for path in pairs(m._gz_files or {}) do files[path] = true end
    for path in pairs(Notes.filling or {}) do files[path] = true end -- (a page being drawn right now: what it has so far)
    if Notes.keepImages() then
        local ok, specs = pcall(Notes.aheadSpecs, m)
        for _i, spec in ipairs(ok and specs or {}) do
            if spec.entry and spec.entry.memo then pcall(Notes.noteFiles, spec.entry.memo, spec.part ~= nil, files) end
        end
    end
    return files
end

--- Keep downloaded attachments under Settings → Notes → limit: the ones
--- used longest ago go first (never `keep`, the one just downloaded).
---
--- What the Notes tab is showing (Notes.boardFiles) is never removed, and isn't counted while
--- it's shown. It was: when the pictures of the notes on the page came to more than the limit
--- had room for, each one that arrived pushed out another the page was showing; the tab was
--- drawn again, found that one missing and asked for it again, and so on for as long as Wi-Fi was
--- up (the owner's Scribe Colorsoft, 2026-12-21: the same eleven pictures downloaded every
--- twelve seconds, the tab redrawn each time). So the folder can hold the limit and the page's
--- own pictures; what a page no longer shows counts again at the next download.
function Notes.pruneFiles(plugin, keep)
    local limit = Notes.prefs(plugin).files_mb * 1024 * 1024
    if limit <= 0 then return 0 end
    local dir = Memos.filesDir()
    local shown = Notes.boardFiles()
    local list, total, held = {}, 0, 0
    for name in lfs.dir(dir) do
        local path = dir .. "/" .. name
        local a = name ~= "." and name ~= ".." and lfs.attributes(path)
        if a and a.mode == "file" then
            if shown[path] then
                held = held + a.size
            else
                list[#list + 1] = { path = path, size = a.size, t = math.max(a.modification or 0, a.access or 0) }
                total = total + a.size
            end
        end
    end
    table.sort(list, function(x, y) return x.t < y.t end)
    local removed = 0
    for _i, f in ipairs(list) do
        if total <= limit then break end
        if f.path ~= keep then
            os.remove(f.path)
            total = total - f.size
            removed = removed + 1
        end
    end
    if removed > 0 then Log.info("notes: removed", removed, "old attachments (limit", Notes.prefs(plugin).files_mb, "MB)") end
    -- (said when it changes: how much the tab's own pictures hold over the limit)
    local over = total + held > limit and math.floor(held / (1024 * 1024) + 0.5) or 0
    if over ~= (Notes.held_mb or 0) then
        Notes.held_mb = over
        if over > 0 then
            Log.info("notes: the pictures the tab is showing are kept over the limit:", over, "MB of theirs,",
                math.floor((total + held) / (1024 * 1024) + 0.5), "MB in all (limit", Notes.prefs(plugin).files_mb, "MB)")
        end
    end
    return removed
end

--- While Wi-Fi is up for a sync: download the pictures in the kept notes
--- (small ones, within the attachment limit), so they show offline.
Notes.PREFETCH_MAX = 2 * 1024 * 1024 -- bytes: bigger pictures wait until opened
function Notes.prefetchPictures(plugin)
    local limit = Notes.prefs(plugin).files_mb * 1024 * 1024
    local _, used = Notes.storage()
    local budget = limit > 0 and math.floor(limit * 0.8) - used or math.huge
    local todo = {}
    for _i, m in ipairs(Notes.notes or {}) do
        for _j, a in ipairs(m.attachments or {}) do
            if tostring(a.type):match("^image/") and not a.link and (a.size or 0) <= Notes.PREFETCH_MAX
                    and lfs.attributes(Memos.filePath(a), "mode") ~= "file" and budget - (a.size or 0) > 0 then
                budget = budget - (a.size or 0)
                todo[#todo + 1] = a
            end
        end
    end
    if #todo == 0 then return end
    Log.info("notes: fetching", #todo, "pictures for offline")
    for _i, a in ipairs(todo) do Notes.fetchFile(plugin, a) end
end

--- Download an attachment in the background (only while Wi-Fi is up), then
--- on_done(its file). Asked again while it's coming (the board asking for a picture
--- the sync's prefetch is already fetching): on_done waits for that download.
function Notes.fetchFile(plugin, att, on_done)
    if att.preview_of then return Notes.makePreview(plugin, att, on_done) end -- (made here, not downloaded)
    local path = Memos.filePath(att)
    local waiting = Notes.fetching[path]
    if waiting then
        Notes.alsoTell(waiting, on_done)
        return
    end
    local ok_net, Net = pcall(require, "gzreader_net")
    if not (ok_net and Net.connected()) then return end
    waiting = { on_done }
    Notes.fetching[path] = waiting
    require("gzreader_async").run(Notes.client(plugin), function(c) return c:download(att, path) end, function(got, err)
        Notes.fetching[path] = nil
        if not got then Log.warn("notes: attachment not downloaded:", tostring(err)) end
        if got then Notes.pruneFiles(plugin, path) end
        if got then for _i, fn in ipairs(waiting) do fn(path) end end
    end, "notes: attachment")
end

--- `on_done` added to those `waiting` for a file that's coming, unless it's among them already.
--- The board asks for a missing picture each time it's drawn, always with the same function:
--- added each time, it was called as many times when the picture came, and every one of those
--- calls drew the board again.
function Notes.alsoTell(waiting, on_done)
    if not on_done then return false end
    for _i, fn in ipairs(waiting) do
        if fn == on_done then return false end
    end
    waiting[#waiting + 1] = on_done
    return true
end

-- A note's entry on the board: its `text` (the note made plain) is worked
-- out when something asks for it. The board draws notes from `memo`, and
-- making every kept note plain at each reload (the tab opened, a note
-- closed, a sync) was most of the time a reload took.
local BoardEntry = { __index = function(e, key)
    if key ~= "text" then return nil end
    local text = Notes.previewText(e.memo)
    rawset(e, "text", text)
    return text
end }

local function boardItems(plugin)
    local items = {}
    for _i, m in ipairs(Notes.sorted(Notes.visible(), plugin)) do
        items[#items + 1] = setmetatable({ memo = m }, BoardEntry)
    end
    if #items == 0 then
        if Notes.last_error then -- not "no notes": say why they didn't load
            items[1] = { text = T(Touch.text(_("Couldn't load your notes. %1\n\nM → Refresh to try again."),
                _("Couldn't load your notes. %1\n\nConnection → Refresh to try again."),
                _("Couldn't load your notes. %1\n\nMenu → Connection → Refresh to try again.")), describe(Notes.last_error)) }
        elseif Notes.refreshing or not Notes.cached_at then -- (nothing kept from before: first load)
            items[1] = { text = _("Loading your notes…") }
        else
            items[1] = { text = Notes.filter.kind == "all" and Touch.text(_("No notes yet. Press N to write one."),
                _("No notes yet. Tap New note to write one."),
                _("No notes yet. Menu → New note to write one."))
                or Touch.text(_("No notes match. Press F to change the filter."), _("No notes match. Tap Filter to change it."),
                _("No notes match. Menu → Filter to change it.")) }
        end
    end
    return items
end

Notes._boardItems = boardItems -- (tests)

--- Touch Kindles: the board's notes in columns (see "notes in columns" above), scrolled `m._gz_y`
--- pixels: only the notes on screen are made; their heights are measured as far down as is shown.
function Notes.drawColumns(m, select_number, cols, rows, view_h, was_at)
    local DateBar = require("gzreader_datebar")
    local bar_w = S(DateBar.WIDTH)
    local full_w = m.item_dimen.w - bar_w
    local cell_w = math.floor(full_w / cols)
    local full = math.max(1, math.floor(view_h / math.max(1, rows))) -- (a full card's place: as tall as a row was)
    local gap = full - math.floor(full * 0.86)                      -- (the room round a note's paper: its tape, tilt and shadow)
    local n = #m.item_table
    local st = { pos = {}, col_h = {}, n = 0 }
    for c = 1, cols do st.col_h[c] = 0 end
    local function height(i) return Notes.paperHeight(m, m.item_table[i].memo, cell_w, full) + gap end
    if m._gz_goto then
        Notes.masonry(st, n, height, 0, math.min(n, m._gz_goto))
        m._gz_y = st.pos[math.min(n, m._gz_goto)] and st.pos[math.min(n, m._gz_goto)][2] or 0
    end
    local y = math.max(0, m._gz_y or 0)
    Notes.masonry(st, n, height, y + view_h)
    -- (the end: the longest column's foot at the bottom of the window; known once every note is placed)
    local function maxY()
        if st.n < n then return nil end
        local tall = 0
        for c = 1, cols do tall = math.max(tall, st.col_h[c]) end
        return math.max(0, tall - view_h)
    end
    if maxY() and y > maxY() then y = maxY() end
    m._gz_y = y
    local shown = Notes.masonryShown(st, y, view_h)
    m.page, m.page_num = 1, 1
    m._gz_scroll = { columns = true, st = st, total = n, height = height, max_y = maxY, rows = rows, cols = cols, cell_h = full, view_h = view_h,
        shift = y - shown.base, at = was_at, bar_w = bar_w, least = S(30) } -- (least: the shortest move that counts)
    local inner = HorizontalGroup:new{ align = "top" }
    local port = Notes.Viewport:new{ dimen = Geom:new{ w = full_w, h = view_h }, shift = y - shown.base, scroll = m._gz_scroll, inner }
    local so = Notes.sort(m.plugin)
    local bar = DateBar:new{ w = bar_w, h = view_h, top = shown.first or 1, shown = math.max(1, shown.count), n = math.max(1, n), show_parent = m.show_parent,
        marks = DateBar.marks(Notes.rowStamps(m.item_table, 1, so.by, so.pinned), tonumber(os.date("%Y"))),
        callback = function(i) m:scrollToNote(i) end }
    table.insert(m.item_group, HorizontalGroup:new{ align = "top", port, bar })
    m._gz_scroll.port, m._gz_scroll.bar = port, bar
    local last = shown.first or 1
    for c = 1, cols do
        local column = VerticalGroup:new{ align = "left", HorizontalSpan:new{ width = cell_w } }
        local layout_col = {}
        local at = shown.base
        for _k, i in ipairs(shown.cols[c]) do
            local e, p = m.item_table[i], st.pos[i]
            e.idx = i
            if p[2] > at then column[#column + 1] = VerticalSpan:new{ width = p[2] - at } end
            local item = StickyItem:new{ entry = e, menu = m, look = Sticky.look(i), show_parent = m.show_parent,
                full_h = full, dimen = Geom:new{ w = cell_w, h = p[3] } }
            column[#column + 1] = item
            layout_col[#layout_col + 1] = item
            at = p[2] + p[3]
            if i > last then last = i end
        end
        inner[#inner + 1] = column
        if #layout_col > 0 then table.insert(m.layout, layout_col) end
    end
    m._gz_first = shown.first or 1
    m._gz_ahead = { kind = "columns", st = st, height = height, y = y, view_h = view_h, first = shown.first or 1, last = last, cell_w = cell_w, full = full }
    return select_number
end

--- Draw the board's page as sticky notes (replaces Menu:updateItems).
-- Compact: a grid of `cols` columns, every note the same size.
local function drawCompact(m, select_number, cols, max_items)
    local rows = NL.rows(cols, m.available_height, S(NL.ROW_MIN_H), max_items)
    m.items_per_page = cols * rows
    m:_recalculateDimen(false)
    if m._gz_goto then m.page = math.max(1, math.min(m:getPageNumber(m._gz_goto), m.page_num)) end
    local per = m.perpage
    local offset = (m.page - 1) * per
    local was_at = m._gz_scroll and m._gz_scroll.at -- (where the notes' window was: kept, for a scroll's refresh)
    m._gz_scroll = nil
    Notes.footerShown(m, true)
    local cell_w = math.floor(m.item_dimen.w / cols)
    local cell_h = math.floor(m.available_height / rows)
    local count, port = per, nil
    local full_w = m.item_dimen.w -- (a line that isn't a note: "Loading…")
    if Notes.scrolling(m.plugin) then
        -- scrolling: one long page, moved by `m._gz_y` pixels. No page number or
        -- arrows: their room is the notes' too.
        Notes.footerShown(m, false)
        local view_h = m.inner_dimen.h - ((m.title_bar and not m.no_title) and m.title_bar:getHeight() or 0)
        if #m.item_table > 0 and m.item_table[1].memo then
            return Notes.drawColumns(m, select_number, cols, rows, view_h, was_at)
        end
        local total = math.ceil(#m.item_table / cols)
        local probe = Notes.scrollLayout(0, view_h, rows, total)
        if m._gz_goto then m._gz_y = math.floor((m._gz_goto - 1) / cols) * probe.cell_h end
        local sl = Notes.scrollLayout(m._gz_y or 0, view_h, rows, total)
        m._gz_y = sl.y
        offset, count, cell_h = sl.first * cols, sl.rows * cols, sl.cell_h
        -- (one page: ZenOS's page indicator, painted from these, stays away too)
        m.page, m.page_num = 1, 1
        -- its scroll bar down the right edge, with the dates the notes run through (gzreader_datebar.lua)
        local DateBar = require("gzreader_datebar")
        local bar_w = S(DateBar.WIDTH)
        full_w = m.item_dimen.w - bar_w
        cell_w = math.floor(full_w / cols)
        m._gz_scroll = { rows = rows, cols = cols, cell_h = cell_h, view_h = view_h, max_y = sl.max_y, shift = sl.shift, at = was_at, bar_w = bar_w }
        port = Notes.Viewport:new{ dimen = Geom:new{ w = full_w, h = view_h }, shift = sl.shift, scroll = m._gz_scroll,
            VerticalGroup:new{ align = "left" } }
        local so = Notes.sort(m.plugin)
        local bar = DateBar:new{ w = bar_w, h = view_h, top = sl.first + 1, shown = rows, n = math.max(1, total), show_parent = m.show_parent,
            marks = DateBar.marks(Notes.rowStamps(m.item_table, cols, so.by, so.pinned), tonumber(os.date("%Y"))),
            callback = function(row) m:scrollTo((row - 1) * cell_h) end }
        table.insert(m.item_group, HorizontalGroup:new{ align = "top", port, bar })
        m._gz_scroll.port = port
        m._gz_scroll.bar = bar
    end
    local row, layout_row
    for i = 1, count do
        local e = m.item_table[offset + i]
        if not e then break end
        e.idx = offset + i
        if offset + i == m.itemnumber then select_number = i end
        if (i - 1) % cols == 0 then
            row = HorizontalGroup:new{ align = "top" }
            layout_row = {}
            table.insert(port and port[1] or m.item_group, row)
            table.insert(m.layout, layout_row)
        end
        local key = e.memo and Touch.letter(KEYS[i]) or nil
        if e.memo and KEYS[i] then m._gz_keyed[i] = e end
        local item = StickyItem:new{ entry = e, menu = m, look = Sticky.look(port and (offset + i) or i), show_parent = m.show_parent,
            shortcut = key, dimen = Geom:new{ w = e.memo and cell_w or full_w, h = cell_h } }
        table.insert(row, item)
        table.insert(layout_row, item)
    end
    m._gz_first = offset + 1
    -- (what the pages before and after are made of: Notes.aheadSpecs)
    m._gz_ahead = port and { kind = "scroll", offset = offset, count = count, screen = cols * rows, cell_w = cell_w, cell_h = cell_h }
        or { kind = "compact", per = per, cell_w = cell_w, cell_h = cell_h }
    return select_number
end

--- Scrolling: the notes' window. Its rows are painted `shift` pixels up, so
--- the first is cut off at the top and the last at the bottom: what they'd
--- paint over (the buttons above, whatever is under) is put back after.
Notes.Viewport = WidgetContainer:extend{ shift = 0 }

function Notes.Viewport:getSize() return Geom:new{ w = self.dimen.w, h = self.dimen.h } end

function Notes.Viewport:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    -- (where it was last painted: a scroll refreshes only there; a new window isn't placed until it's painted)
    if self.scroll then self.scroll.at = { x = x, y = y, w = self.dimen.w, h = self.dimen.h } end
    local inner = self[1]
    local w, h = self.dimen.w, self.dimen.h
    local over = inner:getSize().h - self.shift - h
    local kept = {}
    local function keep(sy, sh)
        sy, sh = math.max(0, sy), math.min(sh, bb:getHeight() - math.max(0, sy))
        if sh <= 0 then return end
        local part = Blitbuffer.new(w, sh, bb:getType())
        part:blitFrom(bb, 0, 0, x, sy, w, sh)
        kept[#kept + 1] = { part, sy, sh }
    end
    if self.shift > 0 then keep(y - self.shift, math.min(self.shift, y)) end
    if over > 0 then keep(y + h, over) end
    inner:paintTo(bb, x, y - self.shift)
    for _i, k in ipairs(kept) do
        bb:blitFrom(k[1], x, k[2], 0, 0, w, k[3])
        k[1]:free()
    end
end

--- The page number and arrows under the notes: there, or (scrolling) away.
function Notes.footerShown(m, shown)
    local pi = m.page_info
    if not pi then return end
    if shown then
        if m._gz_footer then
            for i, w in ipairs(m._gz_footer) do pi[i] = w end
            m._gz_footer = nil
            pi:resetLayout()
        end
    elseif not m._gz_footer then
        m._gz_footer = {}
        for i = #pi, 1, -1 do m._gz_footer[i] = pi[i]; pi[i] = nil end
        pi:resetLayout()
    end
end

-- Full: each note as long as it needs, in `cols` columns (Memos' masonry);
-- pages as gzreader_notelayout.lua lays them out.
local function drawFull(m, select_number, cols, max_items)
    local col_w = math.floor(m.item_dimen.w / cols)
    local note_w = Notes.noteWidth(col_w)
    local page_h = m.available_height
    local sizes = {}
    for i, e in ipairs(m.item_table) do sizes[i] = Notes.measure(e.memo, note_w, page_h) end
    local pages = NL.paginate(sizes, cols, page_h, { max_parts = max_items })
    m._gz_pages = pages
    m.page_num = math.max(1, #pages)
    if m._gz_goto then m.page = NL.pageOf(pages, m._gz_goto) end
    m.page = math.max(1, math.min(m.page or 1, m.page_num))
    local page = pages[m.page] or {}
    local row = HorizontalGroup:new{ align = "top" }
    local columns = {}
    for c = 1, cols do
        -- (a column keeps its width with nothing in it)
        columns[c] = VerticalGroup:new{ align = "left", HorizontalSpan:new{ width = col_w } }
        row[c] = columns[c]
    end
    local letter = {} -- note → its letter on this page (one for all its parts)
    for k, part in ipairs(page) do
        local e = m.item_table[part.note]
        e.idx = part.note
        if part.note == m.itemnumber and not m._gz_selected then select_number = k; m._gz_selected = true end
        if not letter[part.note] then
            letter[part.note] = #m._gz_keyed + 1
            if KEYS[letter[part.note]] then m._gz_keyed[letter[part.note]] = e end
        end
        local size = sizes[part.note]
        local item = StickyItem:new{ entry = e, menu = m, look = Sticky.look(k), show_parent = m.show_parent,
            shortcut = Touch.letter(KEYS[letter[part.note]]), part = part, size = size, dimen = Geom:new{ w = col_w, h = part.h } }
        table.insert(columns[part.col], item)
        table.insert(m.layout, { item }) -- (the 5-way goes from note to note, in order)
        if part.from == 1 then
            for _j, a in ipairs(size.missing or {}) do Notes.fetchFile(m.plugin, a, redrawBoard) end
        end
    end
    m._gz_selected = nil
    table.insert(m.item_group, row)
    m._gz_first = page[1] and page[1].note or 1
    m._gz_ahead = { kind = "full", pages = pages, sizes = sizes, col_w = col_w }
    return select_number
end

---------------------------------------------------------------- drawn ahead

-- Turning a page of the board was the slowest thing left on the Notes tab:
-- every note on the new page painted and tilted. A page already seen costs
-- nothing (its notes' images are kept), so once the board has been still
-- for a moment the notes of the next page, then of the one before, are
-- drawn too: one note at a time, between whatever else the Kindle is asked
-- to do, and nothing if the board is drawn again first (a scroll, a page
-- turn) or something is over it. Not on a Kindle with little memory (the 2
-- and DX: Notes.keepImages).
Notes.AHEAD_DELAY = 0.5 -- seconds the board is still before it starts
Notes.AHEAD_GAP = 0.05  -- …and between two notes
Notes.MEASURE_TURN = 0.04 -- (s) measuring ahead (the columns): at most this long a turn, then a pause
Notes.ahead_run = 0     -- (the board's draws: a newer one ends the older one's drawing ahead)

--- The notes the board `m` would show a page on, then a page back, as its
--- last draw laid them out: { entry, look, shortcut, w, h, part, size,
--- focused } each, what a StickyItem there is made with.
function Notes.aheadSpecs(m)
    local a = m._gz_ahead
    local out = {}
    if type(a) ~= "table" then return out end
    local function add(e, spec)
        if type(e) == "table" and e.memo then
            spec.entry = e
            out[#out + 1] = spec
        end
    end
    if a.kind == "columns" then
        -- the columns: the notes under what's drawn, then those above (the nearest first), each at its own height
        local st = a.st
        Notes.masonry(st, #m.item_table, a.height, a.y + 2 * a.view_h)
        for idx = a.last + 1, st.n do
            if st.pos[idx][2] < a.y + 2 * a.view_h then add(m.item_table[idx], { look = Sticky.look(idx), w = a.cell_w, h = st.pos[idx][3], full = a.full }) end
        end
        for idx = a.first - 1, 1, -1 do
            if st.pos[idx][2] + st.pos[idx][3] <= a.y - a.view_h then break end
            add(m.item_table[idx], { look = Sticky.look(idx), w = a.cell_w, h = st.pos[idx][3], full = a.full })
        end
        return out
    end
    if a.kind == "scroll" then
        -- one long page: the rows under what's drawn, then the rows above (the nearest first)
        if Touch.keys() then return out end -- (a letter by where a note is on screen: not known ahead)
        for idx = a.offset + a.count + 1, a.offset + a.count + a.screen do
            add(m.item_table[idx], { look = Sticky.look(idx), w = a.cell_w, h = a.cell_h })
        end
        for idx = a.offset, math.max(1, a.offset - a.screen + 1), -1 do
            add(m.item_table[idx], { look = Sticky.look(idx), w = a.cell_w, h = a.cell_h })
        end
        return out
    end
    local page, last = m.page or 1, m.page_num or 1
    local after = page < last and page + 1 or 1 -- (as Menu's page keys go round)
    local before = page > 1 and page - 1 or last
    local function onPage(p)
        local first = #out + 1
        if a.kind == "full" then
            local letter, n = {}, 0
            for k, part in ipairs(a.pages[p] or {}) do
                if not letter[part.note] then n = n + 1; letter[part.note] = n end
                add(m.item_table[part.note], { look = Sticky.look(k), shortcut = Touch.letter(KEYS[letter[part.note]]),
                    part = part, size = a.sizes[part.note], w = a.col_w, h = part.h })
            end
        else
            for i = 1, a.per do
                add(m.item_table[(p - 1) * a.per + i], { look = Sticky.look(i), shortcut = Touch.letter(KEYS[i]), w = a.cell_w, h = a.cell_h })
            end
        end
        -- Kindles with keys: a page turn puts the 5-way on the page's first note, drawn with its frame
        local top = out[first]
        if top and not Touch.on() then
            local framed = { focused = true }
            for key, value in pairs(top) do framed[key] = value end
            out[#out + 1] = framed
        end
    end
    if after ~= page then onPage(after) end
    if before ~= page and before ~= after then onPage(before) end
    return out
end

--- Makes sure the image of the note `spec` describes is kept. True when it
--- had to be painted (false: it was there already).
function Notes.aheadDraw(m, spec)
    local as_item = { shortcut = spec.shortcut, look = spec.look, focused = spec.focused == true, part = spec.part, size = spec.size,
        full_h = spec.full, dimen = { w = spec.w, h = spec.h } }
    local kept = Notes.images[Notes.imageKey(as_item, spec.entry.memo)]
    if kept then
        kept.gen = Notes.image_gen -- (still wanted after the next draw's clear-out)
        return false
    end
    -- (made as the board makes it: its init paints the note and keeps the image)
    StickyItem:new{ entry = spec.entry, menu = m, look = spec.look, show_parent = m.show_parent, shortcut = spec.shortcut,
        focused = spec.focused == true, part = spec.part, size = spec.size, full_h = spec.full, dimen = Geom:new{ w = spec.w, h = spec.h } }
    return true
end

--- After a draw of board `m`: its neighbouring pages' notes drawn ahead (see above).
function Notes.drawAhead(m)
    Notes.ahead_run = Notes.ahead_run + 1
    local run = Notes.ahead_run
    if not Notes.keepImages() then return false end
    local specs, i, painted = nil, 0, 0
    local function step()
        if run ~= Notes.ahead_run or m._gz_closed or Notes.board ~= m or not Notes.onTop() then return end
        specs = specs or Notes.aheadSpecs(m)
        while true do
            i = i + 1
            local spec = specs[i]
            if not spec then
                if painted > 0 then Log.info("notes:", painted, "notes drawn ahead") end
                return Notes.measureAhead(m, run) -- (then the notes' heights: see there)
            end
            local ok, drew = pcall(Notes.aheadDraw, m, spec)
            if not ok then
                Log.warn("notes: drawing ahead stopped:", tostring(drew))
                return
            end
            if drew then -- (one note a turn)
                painted = painted + 1
                return UIManager:scheduleIn(Notes.AHEAD_GAP, step)
            end
        end
    end
    UIManager:scheduleIn(Notes.AHEAD_DELAY, step)
    return true
end

--- After drawing ahead, on a board in columns: the notes not measured yet, a
--- few a turn while the board is still, from the top. A jump on the scroll bar
--- then lays out none of the notes above where it lands: on the owner's Scribe
--- Colorsoft a tap there took 3.7 s (2026-12-18, -20), nearly all of it the
--- notes above measured one by one. Nothing is fetched (Notes.paperHeight
--- measures without), and it stops as drawing ahead does.
function Notes.measureAhead(m, run)
    local a = m._gz_ahead
    if not (a and a.kind == "columns" and a.cell_w and a.full) then return false end
    local now = require("socket").gettime
    local i, measured = 0, 0
    local function turn()
        if run ~= Notes.ahead_run or m._gz_closed or Notes.board ~= m or not Notes.onTop() then return end
        local t0 = now()
        while i < #m.item_table do
            i = i + 1
            local memo = m.item_table[i].memo
            if memo and not Notes.heights[Notes.heightKey(memo, a.cell_w, a.full)] then
                local ok, err = pcall(Notes.paperHeight, m, memo, a.cell_w, a.full)
                if not ok then
                    Log.warn("notes: measuring ahead stopped:", tostring(err))
                    return
                end
                measured = measured + 1
                if now() - t0 >= Notes.MEASURE_TURN then return UIManager:scheduleIn(Notes.AHEAD_GAP, turn) end
            end
        end
        if measured > 0 then Log.info("notes:", measured, "notes measured ahead") end
    end
    UIManager:scheduleIn(Notes.AHEAD_GAP, turn)
    return true
end

local function drawBoard(m, select_number)
    -- (opening on a touch Kindle: Menu's own first draw is skipped, the
    -- buttons under the title draw it once they're in: Notes.show)
    if m._gz_hold_draw then return end
    m._gz_drawn = true
    Notes.image_gen = Notes.image_gen + 1
    local old_dimen = m.dimen and m.dimen:copy()
    m.layout = {}
    m.item_group:clear()
    m.page_info:resetLayout()
    m.return_button:resetLayout()
    m.content_group:resetLayout()
    local view = Notes.view(m.plugin)
    local cols = NL.columns(view.columns, m.inner_dimen.w, S(NL.AUTO_MIN_W))
    local max_items = Touch.keys() and #KEYS or nil -- (a letter for every note)
    m._gz_pages, m._gz_keyed, m._gz_ahead = nil, {}, nil
    local page = m.page
    m:_recalculateDimen(false) -- (the room for the notes)
    Notes.filling = {} -- (the pictures of the notes on this page: each note adds its own as it's made)
    if view.display == "full" and m.item_table[1] and m.item_table[1].memo then
        m.page = page -- (Menu counted pages of equal notes: drawFull counts them itself)
        select_number = drawFull(m, select_number, cols, max_items)
    else
        select_number = drawCompact(m, select_number, cols, max_items)
    end
    m._gz_files, Notes.filling = Notes.filling, nil
    m._gz_goto = nil
    m:updatePageInfo(select_number) -- (5-way: the focused note's image, kept too)
    m:mergeTitleBarIntoLayout()
    Notes.dropImages()
    -- (a scroll: only the notes' window changed; the buttons above and the tab bar under it stay as they are)
    local only = m._gz_region
    m._gz_region = nil
    UIManager:setDirty(m.show_parent, function()
        return "ui", only or (old_dimen and old_dimen:combine(m.dimen) or m.dimen)
    end)
    Notes.drawAhead(m)
end

-- The board: a Menu (ZenOS puts its tab bar under it) whose page is drawn as
-- sticky notes. Q, W, E… open notes; N new note; F filter; L layout.
Notes.Board = Menu:extend{}

function Notes.Board:updateItems(select_number) return drawBoard(self, select_number) end

--- The page a note is on (Full: pages hold as many notes as fit).
function Notes.Board:getPageNumber(item_number)
    if self._gz_pages then return NL.pageOf(self._gz_pages, item_number) end
    return Menu.getPageNumber(self, item_number)
end

--- Scrolling (Notes.scrolling): `dy` pixels down (up: negative). True when it moved.
function Notes.Board:scrollBy(dy)
    local sc = self._gz_scroll
    if not sc then return false end
    local to
    if sc.columns then
        -- (the columns: onto the top of a note; the notes as far as it goes are placed first)
        local y = self._gz_y or 0
        Notes.masonry(sc.st, sc.total, sc.height, y + dy + 2 * sc.view_h)
        to = Notes.masonryEnd(sc.st, y, dy, sc.max_y(), sc.least or 0)
    else
        to = Notes.scrollEnd(self._gz_y or 0, dy, sc.cell_h, sc.max_y)
    end
    if to == (self._gz_y or 0) then return false end
    self._gz_y = to
    self._gz_region = self:notesRegion() -- (refreshed: the notes' window only)
    self:updateItems()
    return true
end

--- Scrolling: the notes drawn again where they are, only their window refreshed.
function Notes.Board:redrawNotes()
    self._gz_region = self:notesRegion()
    self:updateItems()
end

--- Scrolling: where the notes' window is on the screen (it moved, not the
--- buttons above it or the tab bar under it: a scroll refreshes only this;
--- the owner, 2026-11-17), or nil before it's been drawn.
function Notes.Board:notesRegion()
    local sc = self._gz_scroll
    local d = sc and sc.at
    if not (d and tonumber(d.x) and tonumber(d.y) and tonumber(d.w) and tonumber(d.h)) then return nil end
    return Geom:new{ x = d.x, y = d.y, w = d.w + (sc.bar_w or 0), h = d.h } -- (and its scroll bar beside it)
end

--- Scrolling: did this gesture start on the notes? One that starts above
--- them (the top of the screen, the buttons) isn't the notes': a swipe down
--- from the top still opens the quick panel.
function Notes.Board:onNotes(ges)
    local sc = self._gz_scroll
    local top = sc and sc.port and sc.port.dimen and sc.port.dimen.y
    local y = ges and ges.pos and ges.pos.y
    return not (top and y) or y >= top
end

--- Scrolling: as the Library's list (the owner, 2026-12-14): a swipe up or
--- down moves the notes by as many rows as the finger went, whole rows, shown
--- once, cleanly; a swipe sideways, a screenful.
function Notes.Board:onSwipe(arg, ges)
    local sc = self._gz_scroll
    if sc and ges and not self:onNotes(ges) then return false end -- (the quick panel's, the tab bar's)
    if sc and ges then
        local d = ges.direction
        self._gz_pan = nil -- (a drag that ended as a swipe is the swipe's)
        if sc.columns then
            -- (the columns: as far as the finger went; sideways, most of a screenful)
            if d == "north" or d == "south" then
                self:scrollBy((d == "north" and 1 or -1) * math.max(sc.least or 0, tonumber(ges.distance) or 0))
            elseif d == "west" or d == "east" then
                self:scrollBy((d == "west" and 1 or -1) * math.floor(sc.view_h * 0.85))
            end
            return true
        end
        if d == "north" or d == "south" then
            local rows = math.max(1, math.floor((tonumber(ges.distance) or 0) / sc.cell_h + 0.5))
            self:scrollBy((d == "north" and 1 or -1) * rows * sc.cell_h)
            return true
        elseif d == "west" or d == "east" then
            self:scrollBy((d == "west" and 1 or -1) * sc.rows * sc.cell_h)
            return true
        end
        return true
    end
    return Menu.onSwipe(self, arg, ges)
end

--- Scrolling: to `y` pixels down the notes (a row's top). True when it moved.
function Notes.Board:scrollTo(y)
    return self:scrollBy(y - (self._gz_y or 0))
end

--- The columns: note `i` at the top of the page (the scroll bar's dates). True when it moved.
function Notes.Board:scrollToNote(i)
    local sc = self._gz_scroll
    if not (sc and sc.columns) then return false end
    i = math.max(1, math.min(sc.total, tonumber(i) or 1))
    Notes.masonry(sc.st, sc.total, sc.height, 0, i)
    local p = sc.st.pos[i]
    if not p then return false end
    Notes.masonry(sc.st, sc.total, sc.height, p[2] + 2 * sc.view_h)
    local max_y = sc.max_y()
    local to = max_y and math.min(p[2], max_y) or p[2]
    if to == (self._gz_y or 0) then return false end
    self._gz_y = to
    self._gz_region = self:notesRegion()
    self:updateItems()
    return true
end

--- Scrolling: a drag moves the notes once, where the finger lifts, by as many
--- rows as it went (nothing is drawn while it moves: steps drawn roughly on
--- the way left rows cut off and ghosts to clear).
function Notes.Board:onPan(arg, ges)
    if self._gz_scroll and ges and not ges.mousewheel_direction then
        if not self:onNotes(ges) then self._gz_pan = nil; return false end
        local pan = self._gz_pan
        if not pan then
            pan = { y0 = self._gz_y or 0 }
            self._gz_pan = pan
        end
        -- (how far the finger is from where it began: down is positive)
        local rel = ges.relative and ges.relative.y
        if not rel then
            rel = (ges.direction == "north" and -1 or ges.direction == "south" and 1 or 0) * (tonumber(ges.distance) or 0)
        end
        pan.rel = rel
        return true
    end
    return Menu.onPan(self, arg, ges)
end

function Notes.Board:onGzPanRelease()
    local pan = self._gz_pan
    self._gz_pan = nil
    if not (pan and self._gz_scroll) then return false end
    self:scrollTo(pan.y0 - (pan.rel or 0))
    return true
end

--- Scrolling: the page keys (if any) move most of a screenful.
function Notes.Board:onGotoPage(page)
    local sc = self._gz_scroll
    if sc then
        self:scrollBy((page > (self.page or 1) and 1 or -1) * (sc.columns and math.floor(sc.view_h * 0.85) or sc.rows * sc.cell_h))
        return true
    end
    return Menu.onGotoPage(self, page)
end

function Notes.Board:onMenuSelect(item)
    if item.memo then Notes.showNote(self.plugin, item.memo) end
    return true
end

function Notes.Board:onSelectByShortCut(arg, keyevent)
    local k = keyevent and keyevent.key
    if k == "N" then Notes.edit(self.plugin); return true end
    if k == "J" then Notes.journal(self.plugin); return true end
    -- (Z X C V B switch the bottom tabs: not those)
    if k == "K" then Notes.showSearch(self.plugin); return true end
    if k == "H" then Notes.showMenu(self.plugin); return true end
    if k == "G" then Notes.showTags(self.plugin); return true end
    if k == "D" then Notes.toggleDrawings(self.plugin); return true end
    if k == "A" then Notes.setFilter(self.plugin, { kind = "all" }); return true end
    if k == "F" then Notes.showFilter(self.plugin); return true end
    if k == "M" then Notes.showConnection(self.plugin); return true end
    if k == "L" then Notes.refreshNow(self.plugin); return true end
    if k == "S" then Notes.showSort(self.plugin); return true end
    for i, key in ipairs(KEYS) do
        if key == k then -- the note with that letter on this page
            local e = self._gz_keyed and self._gz_keyed[i]
            if e and e.memo then self:onMenuSelect(e) end
            return true
        end
    end
    return Menu.onSelectByShortCut(self, arg, keyevent)
end

function Notes.title()
    local label = Notes.filterLabel()
    return label == _("All notes") and _("Notes") or (_("Notes") .. " \u{00B7} " .. label)
end

--- Redraw the board with the current notes and filter.
function Notes.reloadBoard(keep_page)
    local b = Notes.board
    if not b or b._gz_closed then return end
    if not keep_page then b._gz_y = 0 end -- (scrolling: other notes, from the top)
    b:switchItemTable(Notes.title(), boardItems(b.plugin), keep_page and -1 or nil)
    pcall(Notes.decorate, b)
    -- touch: the tag chips show the filter in use and your most used tags
    local sig = Notes.homeSignature(b.plugin)
    if Touch.on() and b._gz_home_sig ~= sig then
        b._gz_home_sig = sig
        Touch.actionRow(b, Notes.actions(b.plugin), Notes.homeRows(b.plugin), true)
    end
end

--- ZenOS's status row (clock, battery, Wi-Fi) in the title, like other tabs.
function Notes.decorate(menu, label)
    return require("gzreader_tabs").decorate(menu, label or Notes.title())
end


Notes.ICON_DIR = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/icons/panel/"

--- Note, Draw and Journal's colours on a colour screen (Notes.actions).
Notes.ACTION_COLOURS = { "#fbf0b8", "#e3d5f5", "#d2ecd0" } -- (Note yellow, Draw purple, Journal green: the owner, 2026-12-16)

--- Refresh on the board (where Layout was): send what's waiting and fetch the notes now, Wi-Fi turned
--- on for it when it's only on when needed; says so, and why when it couldn't.
function Notes.refreshNow(plugin)
    if require("gzreader_net").usb then return info(_("Notes come with the next sync with your computer."), 3) end
    if not Notes.client(plugin):isConnected() then return Notes.showConnection(plugin) end
    pcall(function() UIManager:show(require("ui/widget/notification"):new{ text = _("Refreshing notes…"), timeout = 2 }) end)
    require("gzreader_net").run(function()
        Notes.refresh(plugin, function(ok, err)
            Notes.reloadBoard(true)
            if not ok and err then info(describe(err), 4) end
        end)
    end, { reason = "notes" })
end

--- Touch Kindles: the buttons under the Notes tab's title, one row: Note (a
--- new note), Draw (a new note that opens on a page to draw on) and Journal
--- (a journal entry), each with its picture; then icons for Sort, Filter,
--- Layout and Search; in full screen also an X to leave it (full screen is
--- turned on in Layout; no icon for it, the owner 2026-11-26). Under them
--- (Notes.homeRows): what's shown: All, your tags, Drawings. Connection is
--- in Filter.
function Notes.actions(plugin)
    local full = Notes.fullscreen(plugin)
    local function icon(name) return Notes.ICON_DIR .. name .. ".svg" end
    -- (a colour screen: each in a colour of its own: yellow, purple, green)
    local Colour = require("gzreader_colour")
    local acts = {
        { _("Note"), function() Notes.edit(plugin) end, icon_file = icon("quicknote"), background = Colour.of(Notes.ACTION_COLOURS[1]) },
        { _("Draw"), function() Notes.draw(plugin) end, icon_file = Notes.ICON_DIR .. "../draw/pen.svg", background = Colour.of(Notes.ACTION_COLOURS[2]) },
        { _("Journal"), function() Notes.journal(plugin) end, icon_file = icon("journal"), background = Colour.of(Notes.ACTION_COLOURS[3]) },
        { icon_file = icon("sort"), label = _("Sort"), callback = function() Notes.showSort(plugin) end },
        { icon_file = icon("filter"), label = _("Filter"), callback = function() Notes.showFilter(plugin) end },
        { icon_file = icon("sync"), label = _("Refresh"), callback = function() Notes.refreshNow(plugin) end },
        { icon_file = icon("search"), label = _("Search"), callback = function() Notes.showSearch(plugin) end },
    }
    if full then
        acts[#acts + 1] = { icon_file = icon("close"), label = _("Leave full screen"),
            callback = function() Notes.setFullscreen(plugin, false) end }
    end
    return acts
end

Notes.HOME_TAGS = 3 -- tags with a chip of their own (the most used; the rest: Filter → Tag)

--- The tags with a chip on the Notes tab: the one being shown, then your most used.
function Notes.homeTags(plugin)
    local out, seen = {}, {}
    local f = Notes.filter
    if f.kind == "tag" then out[1] = f.value; seen[f.value] = true end
    -- (not a journal entry's mood and activity tags: every entry has them)
    local Journal = require("gzreader_journal")
    local js = Notes.journalSettings(plugin)
    local skip = {}
    for _i, k in ipairs({ "moodTagPrefix", "feelingTagPrefix", "impactTagPrefix", "activityTagPrefix" }) do
        local pre = Journal.normalizePrefix(js[k])
        if pre ~= "" then skip[#skip + 1] = pre end
    end
    for _i, t in ipairs(Notes.allTags(plugin)) do
        if #out >= Notes.HOME_TAGS then break end
        local journal = false
        for _j, pre in ipairs(skip) do if t.tag:sub(1, #pre) == pre then journal = true end end
        if not seen[t.tag] and not journal then out[#out + 1] = t.tag; seen[t.tag] = true end
    end
    return out
end

--- Touch Kindles, under Notes.actions: a row to choose what's shown: All,
--- your most used tags, Drawings.
function Notes.homeRows(plugin)
    local f = Notes.filter
    local tags = { { _("All"), function() Notes.setFilter(plugin, { kind = "all" }) end, chosen = f.kind == "all" } }
    for _i, tag in ipairs(Notes.homeTags(plugin)) do
        local short = #tag > 12 and (tag:sub(1, 11):gsub("[\128-\191]*$", "") .. "\u{2026}") or tag
        tags[#tags + 1] = { "#" .. short, function() Notes.setFilter(plugin, { kind = "tag", value = tag }) end,
            chosen = f.kind == "tag" and f.value == tag, background = Notes.tagTint(tag) }
    end
    tags[#tags + 1] = { _("Drawings"), function() Notes.toggleDrawings(plugin) end, chosen = f.kind == "drawings" }
    return { tags }
end

--- What the tag chips show (they're put in again only when this changes).
function Notes.homeSignature(plugin)
    local f = Notes.filter
    return table.concat(Notes.homeTags(plugin), ",") .. "|" .. tostring(f.kind) .. "|" .. tostring(f.value)
end

--- Drawings (a chip; D): only the notes with a sheet, or back to all of them.
function Notes.toggleDrawings(plugin)
    return Notes.setFilter(plugin, { kind = Notes.filter.kind == "drawings" and "all" or "drawings" })
end

--- Keep the board's note images while the tab is closed (not on a Kindle
--- with 128 MB: the 2 and DX; the same line as laying books out ahead).
function Notes.keepImages()
    local ok, possible = pcall(function() return require("gzreader_layout").possible() end)
    return ok and possible == true
end

-- Keyboard Kindles: the keys under the Notes tab's title (H lists them all).
Notes.KEY_HINT = _("N note  \u{00B7}  J journal  \u{00B7}  K search  \u{00B7}  G tags  \u{00B7}  H all keys")

--- The Notes tab (the tab bar's Notes button).
function Notes.show(plugin)
    local lock = package.loaded.gzreader_lock
    if lock and lock.guard(function() Notes.show(plugin) end) then return end
    require("gzreader_tabs").closeOthers(Notes.TAB_ID)
    Notes._mood_prefix = Notes.journalSettings(plugin).moodTagPrefix -- (the faces beside entries' times)
    Notes.tag_colors = plugin.store and plugin.store.memos and plugin.store.memos.tag_colors -- (the tags' colours, from Memos)
    if Notes.board and not Notes.board._gz_closed then
        Notes.reloadBoard(true)
        return Notes.board
    end
    if not Notes.client(plugin):isConnected() then return Notes.showConnect(plugin) end
    if not Notes.notes then Notes.loadCache(plugin) end
    -- beside a book (gzreader_notespane.lua): the board in the notes' part, no tab bar
    local Pane = require("gzreader_notespane")
    local in_pane = Pane.active()
    local pw, ph = Pane.size()
    -- no tab bar: beside a book, Layout → Full screen, or over a book (the Notes
    -- tile while reading on a smaller screen: gzreader_tabs.lua's Tabs.overBook)
    local bare = in_pane or Notes.fullscreen(plugin) or require("gzreader_tabs").overBook()
    local menu = Notes.Board:new{
        _gz_private_note = true,
        width = in_pane and pw or nil, height = in_pane and ph or nil,
        title = Notes.title(),
        -- (touch: buttons in their place, Notes.actions)
        subtitle = Touch.text(Notes.KEY_HINT, Notes.KEY_HINT,
            _("Menu: new note, journal, search, filter, layout  \u{00B7}  Press opens a note")),
        item_table = boardItems(plugin),
        covers_fullscreen = not in_pane, is_borderless = true, is_popout = false, title_bar_fm_style = true,
        -- Layout → Full screen: a name, so ZenOS doesn't make room for the tab
        -- bar, and the tab's id only once it's made (ZenOS adds the bar a moment
        -- later to a view that says which tab it is)
        name = bare and Notes.FULLSCREEN_NAME or nil,
        _gz_navbar_tab_id = not bare and Notes.TAB_ID or nil,
        plugin = plugin,
        -- touch Kindles: the board is drawn once its buttons are in (they
        -- make the title taller: a first draw before them was thrown away)
        _gz_hold_draw = Touch.on() or nil,
    }
    menu._gz_navbar_tab_id = Notes.TAB_ID -- (GZreader's own tabs close each other by it)
    if Touch.on() then -- (scrolling: a drag ends)
        menu.ges_events.GzPanRelease = { GestureRange:new{ ges = "pan_release", range = function() return menu.dimen end } }
    end
    menu.key_events.LeftButtonTap = nil -- (KOReader's Menu also maps the Menu key)
    if Touch.dpad() then
        -- Kindle 4: no letter keys and no buttons; Menu opens what they'd do
        -- (keyboard Kindles: H lists every key; Menu is the quick panel there)
        menu.key_events.GzMenu = { { "Menu" } }
        menu.onGzMenu = function() Notes.showMenu(plugin); return true end
        -- (under the tab bar, ZenOS takes the Menu key first and asks the tab for its
        -- options this way; without it Menu opened the quick panel and the Kindle 4
        -- had no way to a new note)
        menu.onGzOptions = menu.onGzMenu
    end
    -- Alt + Q, W, E, R, T… (the Kindle Keyboard's 1-9) switch the bottom tabs, as in the Grimmory tab
    local digits = { "1", "2", "3", "4", "5", "6", "7", "8", "9" }
    local row = { "Q", "W", "E", "R", "T", "Y", "U", "I", "O" }
    menu.key_events.GzTabKey = { { digits }, { "Alt", digits }, { "Alt", row } }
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
        if Notes.board == m then Notes.board = nil end
        -- (beside a book: the book has the whole screen again)
        if m._gz_in_pane then UIManager:nextTick(function() require("gzreader_splitview").endNotes() end) end
        if not Notes.keepImages() then Notes.dropImages(true) end
        Notes.dropRetired() -- (set aside while this board showed them)
        if orig_close then return orig_close(m, ...) end
    end
    Notes.board = menu
    pcall(Notes.decorate, menu)
    menu._gz_hold_draw = nil
    menu._gz_home_sig = Notes.homeSignature(plugin)
    Touch.actionRow(menu, Notes.actions(plugin), Notes.homeRows(plugin))
    if not menu._gz_drawn then menu:updateItems(1) end
    menu._gz_in_pane = in_pane or nil
    Pane.show(menu)
    Notes.syncOnOpen(plugin)
    return menu
end

---------------------------------------------------------------- one note

--- A note's own page reads in the note editor's font (KOReader's, as
--- gzreader_richedit.lua's RichEdit.face: the same sizes), so a note looks
--- the same opened as written; the Notes tab's sticky notes keep the
--- handwriting font (the owner, 2026-11-16).
Notes.PAGE_TEXT = 20
Notes.PAGE_HEADING = { 28, 24, 22, 21, 20, 20 }
function Notes.pageFace(size, bold)
    return Font:getFace(bold and "NotoSans-Bold.ttf" or "cfont", size) or Font:getFace("cfont", size)
end

local NoteView = InputContainer:extend{ covers_fullscreen = true, memo = nil, plugin = nil, focus = nil }
Notes._NoteView = NoteView -- (tests)

function NoteView:init()
    local sw, sh = require("gzreader_notespane").size()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    self.key_events = {
        Close = { { Device.input and Device.input.group and Device.input.group.Back or "Back" } },
        Pick = { { KEYS } },
        -- Alt + E / P: the Kindle Keyboard's kernel may send these as 3 / 0
        Edit = { { "Alt", "E" }, { "Alt", "3" }, { "3" } },
        Pin = { { "Alt", "P" }, { "Alt", "0" }, { "0" } },
        Options = { { "M" }, { "Menu" } },
        PageDown = { { { "RPgFwd", "LPgFwd" } } },
        PageUp = { { { "RPgBack", "LPgBack" } } },
        -- the 5-way: choose a checklist item or attachment, Press ticks / opens it
        FocusUp = { { "Up" } },
        FocusDown = { { "Down" } },
        PickFocused = { { "Press" } },
    }
    self:build()
end

function NoteView:moveFocus(dir)
    local n = #(self.picks or {})
    if n == 0 then return dir > 0 and self:onPageDown() or self:onPageUp() end
    self.focus = math.max(1, math.min(n, (self.focus or (dir > 0 and 0 or n + 1)) + dir))
    self:refresh()
    return true
end

function NoteView:onFocusUp() return self:moveFocus(-1) end
function NoteView:onFocusDown() return self:moveFocus(1) end
function NoteView:onPickFocused()
    if self.focus and self.picks and self.picks[self.focus] then return self:pickIndex(self.focus) end
    return true
end

function NoteView:build()
    local sw, sh = self.dimen.w, self.dimen.h
    local m = self.memo
    local margin = S(24)
    local inner = sw - 2 * margin
    local g = VerticalGroup:new{ align = "left" }
    local function add(w) g[#g + 1] = w end
    local function iconLine(icon, text, face, bold, color)
        return HorizontalGroup:new{ align = "center",
            TextWidget:new{ text = Sticky.ICONS[icon] .. " ", face = Sticky.iconFace(15), fgcolor = color },
            TextWidget:new{ text = text, face = face, bold = bold, fgcolor = color, max_width = inner - S(30) } }
    end
    self.picks = {}
    add(VerticalSpan:new{ width = S(14) })
    local space = Notes.spaceTitle(self.plugin, m.space)
    -- (the date and the rest are under the note's name in the top bar, on every Kindle)
    local para = {}
    -- (the lines gathered, as Memos shows them: bold, italic, struck, code and links drawn so, quotes,
    -- list items, rules and tables; gzreader_inline.lua)
    local Inline = require("gzreader_inline")
    local function flush()
        for _i, w in ipairs(Inline.widgets(para, inner, Notes.PAGE_TEXT)) do add(w) end
        para = {}
    end
    -- the text, as the web shows it: a <details> section folded under its
    -- title (a tap or its letter opens it), code in a grey box, a line of
    -- tags as chips where it is. A journal entry's mood, feeling, cause and
    -- activity tags are drawn as the fork's state of mind panel after the
    -- text (gzreader_journalstate.lua), and left out of their line.
    local page = Sticky.page(m.content)
    local journal = Notes.journalSettings(self.plugin)
    local JState = require("gzreader_journalstate")
    local mind = JState.of((m.tags and #m.tags > 0) and m.tags or Notes.tagsIn(m.content), journal)
    self.opened = self.opened or {}
    local n_check = 0
    -- (items into a column `width` wide: `put` adds a widget, `say` a line to the
    -- paragraph being gathered, `done` writes it; the page's own at the top)
    local function lay(items, width, path, put, say, done)
        for k, l in ipairs(items) do
            if l.kind == "check" then
                done()
                n_check = n_check + 1
                local key = Touch.letter(KEYS[#self.picks + 1])
                self.picks[#self.picks + 1] = { check = n_check }
                local focused = self.focus == #self.picks
                local sc = key and Menu.getItemShortCutIcon(nil, Geom:new{ w = S(26), h = S(26) }, key, "square")
                put(self:tappable(#self.picks, FrameContainer:new{ padding = S(3), margin = 0, bordersize = focused and Size.border.thick or 0, width = width,
                    HorizontalGroup:new{ align = "center", sc or HorizontalSpan:new{ width = Touch.keys() and S(26) or 0 }, HorizontalSpan:new{ width = Touch.keys() and S(10) or 0 },
                        TextWidget:new{ text = l.done and "\u{2611}" or "\u{2610}", face = Font:getFace("cfont", 26) },
                        HorizontalSpan:new{ width = S(8) },
                        -- (its words formatted, and wrapped when they're long)
                        Inline.text{ text = l.text, width = width - S(90), size = Notes.PAGE_TEXT,
                            color = l.done and Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_BLACK } } }))
            elseif l.kind == "heading" then
                done()
                put(VerticalSpan:new{ width = S(6) })
                put(Inline.text{ text = l.text, width = width, size = Notes.PAGE_HEADING[l.level] or Notes.PAGE_TEXT, bold = true })
            elseif l.kind == "image" then
                done()
                local pic = Notes.pictureFor(self.plugin, m, l.src, width, math.floor(sh * 0.45), function()
                    if not self.closed then self:build(); UIManager:setDirty(self, "ui") end
                end, l.width or "own")
                if pic then
                    -- placed as in Memos (left, center or right; sized in the editor)
                    local pw = pic:getSize().w
                    local room = math.max(0, width - pw)
                    local before = l.align == "center" and math.floor(room / 2) or l.align == "right" and room or 0
                    put(VerticalSpan:new{ width = S(6) })
                    put(before > 0 and HorizontalGroup:new{ HorizontalSpan:new{ width = before }, pic } or pic)
                    put(VerticalSpan:new{ width = S(6) })
                end
            elseif l.kind == "tags" then
                local list = {}
                for _j, t in ipairs(l.tags) do if not JState.isShown(mind, t) then list[#list + 1] = t end end
                if #list > 0 then
                    done()
                    put(VerticalSpan:new{ width = S(6) })
                    put(Notes.tagChips(list, width, Notes.pageFace(16)))
                    put(VerticalSpan:new{ width = S(6) })
                end
            elseif l.kind == "code" then
                done()
                n_check = n_check + (l.checks or 0)
                put(VerticalSpan:new{ width = S(4) })
                put(Notes.codeBox(l, width))
                put(VerticalSpan:new{ width = S(4) })
            elseif l.kind == "details" then
                done()
                local where = path .. "." .. k
                local open = self.opened[where]
                if open == nil then open = l.open end
                local key = Touch.letter(KEYS[#self.picks + 1])
                self.picks[#self.picks + 1] = { details = where, open = open }
                local focused = self.focus == #self.picks
                local sc = key and Menu.getItemShortCutIcon(nil, Geom:new{ w = S(26), h = S(26) }, key, "square")
                put(self:tappable(#self.picks, FrameContainer:new{ padding = S(3), margin = 0, bordersize = focused and Size.border.thick or 0, width = width,
                    HorizontalGroup:new{ align = "center", sc or HorizontalSpan:new{ width = Touch.keys() and S(26) or 0 }, HorizontalSpan:new{ width = Touch.keys() and S(10) or 0 },
                        require("gzreader_chevron").widget{ size = S(22), open = open },
                        HorizontalSpan:new{ width = S(6) },
                        TextWidget:new{ text = (l.summary and l.summary ~= "") and l.summary or _("Details"),
                            face = Notes.pageFace(Notes.PAGE_TEXT), max_width = width - S(80) } } }))
                if open then
                    local sub = VerticalGroup:new{ align = "left" }
                    local sub_words = {}
                    local function sub_done()
                        for _i, w in ipairs(Inline.widgets(sub_words, width - S(28), Notes.PAGE_TEXT)) do sub[#sub + 1] = w end
                        sub_words = {}
                    end
                    lay(l.items, width - S(28), where, function(w) sub[#sub + 1] = w end,
                        function(t) sub_words[#sub_words + 1] = t end, sub_done)
                    put(HorizontalGroup:new{ align = "top", HorizontalSpan:new{ width = S(28) }, sub })
                    put(VerticalSpan:new{ width = S(6) })
                else
                    n_check = n_check + Sticky.pageChecks(l.items) -- (Sticky.toggle counts them)
                end
            else
                say(l.text)
            end
        end
        done()
    end
    lay(page, inner, "", add, function(t) para[#para + 1] = t end, flush)
    -- the state of mind panel (each item shows the notes with its tag)
    if mind then
        add(VerticalSpan:new{ width = S(10) })
        add(JState.widget(mind, inner, { colour = require("gzreader_colour").enabled(), item = function(tag, w)
            -- (keyboard Kindles: its letter before it, as checklist items have)
            local key = Touch.letter(KEYS[#self.picks + 1])
            self.picks[#self.picks + 1] = { tag = tag }
            local idx = #self.picks
            local sc = key and Menu.getItemShortCutIcon(nil, Geom:new{ w = S(22), h = S(22) }, key, "square")
            if sc then w = HorizontalGroup:new{ align = "center", sc, HorizontalSpan:new{ width = S(4) }, w } end
            if self.focus == idx then
                w = FrameContainer:new{ bordersize = Size.border.thick, padding = 0, margin = 0, radius = S(6), w }
            end
            return self:tappable(idx, w)
        end }))
        add(VerticalSpan:new{ width = S(6) })
    end
    -- its PDFs, a page at a time with ‹ › under them (the writing on a page
    -- shown on it), as the Memos fork shows them; then its drawings
    local shown, on_view = {}, {}
    for _i, a in ipairs(require("gzreader_pdfview").pdfs(Notes.attachmentsBelow(m))) do
        local w = self:pdfWidget(a, inner, math.floor((sh - require("gzreader_notebar").height()) * require("gzreader_pdfview").HEIGHT))
        if w then
            shown[a], on_view[a] = true, true
            add(VerticalSpan:new{ width = S(10) })
            add(w)
        end
    end
    -- the note's drawings, after its text, as wide as the page (a tap opens one)
    local sheets = {}
    for _i, a in ipairs(Notes.drawings(m)) do
        local on_pdf = Notes.writingOf(m, a)
        if on_pdf and on_view[on_pdf] then shown[a] = true else sheets[#sheets + 1] = a end
    end
    for i, a in ipairs(sheets) do
        shown[a] = true
        local pic = Notes.drawingWidget(self.plugin, a, inner, math.floor(sh * 0.55), function()
            if not self.closed then self:build(); UIManager:setDirty(self, "ui") end
        end)
        add(VerticalSpan:new{ width = S(8) })
        local on_pdf, pdf_page = Notes.writingOf(m, a)
        if on_pdf then
            -- writing on one of the note's PDFs: which PDF and page (a tap opens the PDF there)
            local key = pic and Touch.letter(KEYS[#self.picks + 1])
            local text = T(_("%1, page %2"), on_pdf.filename or _("PDF"), pdf_page)
            add(TextWidget:new{ text = key and (text .. "  \u{00B7}  " .. T(_("%1 opens it"), key)) or text,
                face = Font:getFace("cfont", 14), fgcolor = Blitbuffer.COLOR_DARK_GRAY })
            add(VerticalSpan:new{ width = S(4) })
        elseif #sheets > 1 then
            -- several sheets: which page each is (every Kindle shows them all; only touch Kindles draw)
            local key = pic and Touch.letter(KEYS[#self.picks + 1])
            add(TextWidget:new{ text = Notes.pageCaption(i, #sheets, key), face = Font:getFace("cfont", 14),
                fgcolor = Blitbuffer.COLOR_DARK_GRAY })
            add(VerticalSpan:new{ width = S(4) })
        end
        if pic then
            self.picks[#self.picks + 1] = { att = a }
            local focused = self.focus == #self.picks
            add(self:tappable(#self.picks, FrameContainer:new{ padding = 0, margin = 0,
                bordersize = focused and Size.border.thick or 0, pic }))
        else
            add(TextWidget:new{ text = _("(drawing: downloading…)"), face = Font:getFace("cfont", 15), fgcolor = Blitbuffer.COLOR_DARK_GRAY })
        end
    end
    add(VerticalSpan:new{ width = S(12) })
    -- (tags: as chips where their line is, a journal entry's at the top; a
    -- tag inside a sentence stays in it, as on the web)
    if m.place then
        add(VerticalSpan:new{ width = S(4) })
        add(iconLine("place", m.place, Font:getFace("cfont", 17)))
    end
    local listed, gallery = {}, {}
    for _i, a in ipairs(Notes.attachmentsBelow(m)) do -- (the ones in the text are shown there)
        if not shown[a] then
            -- (photos: pictures, as Memos' web app shows a note's attached pictures; the rest: rows)
            if Notes.isGalleryPhoto(a) then gallery[#gallery + 1] = a else listed[#listed + 1] = a end
        end
    end
    if #gallery > 0 then
        add(VerticalSpan:new{ width = S(12) })
        local cols = Notes.galleryColumns(inner)
        local gap = S(8)
        local cell = math.floor((inner - gap * (cols - 1)) / cols)
        local row
        for k, a in ipairs(gallery) do
            if (k - 1) % cols == 0 then
                if row then add(row); add(VerticalSpan:new{ width = gap }) end
                row = HorizontalGroup:new{ align = "center" }
            else
                row[#row + 1] = HorizontalSpan:new{ width = gap }
            end
            local uid = tostring(a.name):match("attachments/(.+)$") or ""
            local pic = Notes.pictureFor(self.plugin, m, "/file/attachments/" .. uid .. "/" .. tostring(a.filename or "photo"),
                cell - 2, cell - 2, function()
                    if not self.closed then self:build(); UIManager:setDirty(self, "ui") end
                end)
            local inside = pic or TextWidget:new{ text = a.filename or "?", face = Font:getFace("cfont", 13),
                fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = cell - S(12) }
            self.picks[#self.picks + 1] = { att = a }
            local focused = self.focus == #self.picks
            local box = FrameContainer:new{ width = cell, height = cell, padding = 0, margin = 0,
                bordersize = focused and Size.border.thick or 0, background = Blitbuffer.COLOR_WHITE,
                CenterContainer:new{ dimen = Geom:new{ w = cell - 2 * (focused and Size.border.thick or 0), h = cell - 2 * (focused and Size.border.thick or 0) }, inside } }
            row[#row + 1] = self:tappable(#self.picks, box)
        end
        if row then add(row) end
    end
    if #listed > 0 then
        add(VerticalSpan:new{ width = S(14) })
        add(TextWidget:new{ text = _("Attachments"), face = Font:getFace("smalltfont", 17), bold = true })
        add(VerticalSpan:new{ width = S(6) })
        for _i, a in ipairs(listed) do
            local key = Touch.letter(KEYS[#self.picks + 1])
            self.picks[#self.picks + 1] = { att = a }
            local focused = self.focus == #self.picks
            local sc = key and Menu.getItemShortCutIcon(nil, Geom:new{ w = S(26), h = S(26) }, key, "square")
            local here = lfs.attributes(Memos.filePath(a), "mode") == "file"
            local size = a.size and (a.size >= 1048576 and string.format("%.1f MB", a.size / 1048576)
                or string.format("%d KB", math.max(1, math.floor(a.size / 1024)))) or ""
            add(self:tappable(#self.picks, FrameContainer:new{ padding = S(8), bordersize = focused and Size.border.thick or Size.border.thin,
                radius = S(4), width = inner,
                HorizontalGroup:new{ align = "center", sc or HorizontalSpan:new{ width = Touch.keys() and S(26) or 0 }, HorizontalSpan:new{ width = Touch.keys() and S(10) or 0 },
                    TextWidget:new{ text = (tostring(a.type):match("^image/") and Sticky.ICONS.image or Sticky.ICONS.pdf) .. "  ",
                        face = Sticky.iconFace(18) },
                    TextWidget:new{ text = a.filename or "?", face = Font:getFace("cfont", 18), max_width = inner - S(170) },
                    HorizontalSpan:new{ width = S(10) },
                    TextWidget:new{ text = size .. (here and "" or (" \u{00B7} " .. _("download"))), face = Font:getFace("cfont", 14),
                        fgcolor = Blitbuffer.COLOR_DARK_GRAY } } }))
        end
    end
    local hint = (#self.picks > 0 and (KEYS[1] .. (#self.picks > 1 and ("\u{2013}" .. KEYS[math.min(#self.picks, #KEYS)]) or "") .. "  "
        .. (n_check > 0 and _("tick / open") or _("open")) .. "     ") or "")
        .. _("Alt+E edit     Alt+P pin     M more     Back board")
    local title_h, footer_h = require("gzreader_notebar").height(), S(34)
    local footer
    if not Touch.on() then
        if not Touch.keys() then -- (Kindle 4: the 5-way and Menu)
            hint = (#self.picks > 0 and ("\u{25B2} \u{25BC} " .. _("choose") .. "   Press " .. (n_check > 0 and _("tick / open") or _("open")) .. "     ") or "")
                .. _("Menu: edit, pin     Back: board")
        end
        footer = CenterContainer:new{ dimen = Geom:new{ w = sw, h = footer_h },
            TextWidget:new{ text = hint, face = Font:getFace("cfont", 13), fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = sw - S(20) } }
    else
        -- touch: the drawing screen's top bar (NoteView:topBar) has Edit, Pin, ⋮ and ←;
        -- ticking an item or opening an attachment is a tap on it
        title_h, footer_h = require("gzreader_notebar").height(), S(8)
        footer = VerticalSpan:new{ width = footer_h }
    end
    local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
    local content_h = sh - title_h - footer_h
    local kept_y = self.scroller and self.scroller._scroll_offset_y or 0
    self.scroller = ScrollableContainer:new{
        dimen = Geom:new{ w = sw, h = content_h }, show_parent = self,
        HorizontalGroup:new{ align = "top", HorizontalSpan:new{ width = margin }, g },
    }
    if kept_y > 0 then
        -- (laid out again, after a tick or a section opened: still where you were)
        self.scroller:initState()
        self.scroller._scroll_offset_y = math.min(kept_y, self.scroller._max_scroll_offset_y or 0)
    end
    -- (the note moves with the finger, as a daily paper story: fewer steps, a flick a screenful)
    require("gzreader_livescroll").on(self.scroller, { free = true, coarse = true })
    self[1] = FrameContainer:new{
        width = sw, height = sh, padding = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{
            self:topBar(sw, title_h, space),
            self.scroller,
            footer,
        },
    }
end

--- The drawing screen's top bar (gzreader_notebar.lua), as the editor has (without a
--- touch screen: the name and the line under it, "M more" at the right; keys do the rest):
---   ←  The note's name                     📌  🗃  🗑  ⋮  [Edit]
---      when · its space · pinned · not sent yet
--- ← back to the board, the pin pins or unpins, 🗃 archives, 🗑 deletes (asks
--- first), ⋮ is the note's More, Edit edits. An archived note: 🗑 ⋮ [Restore].
function NoteView:topBar(sw, h, space)
    local NoteBar = require("gzreader_notebar")
    local m = self.memo
    local hint = { Sticky.when(m.created) }
    if space then hint[#hint + 1] = T(_("in %1"), space) end
    if m.pinned then hint[#hint + 1] = _("pinned") end
    if m.pending then hint[#hint + 1] = _("not sent yet") end
    local heading = Notes.headingAndRest(m.content or "")
    self.bar_title = heading and NoteBar.nameOf(heading) or NoteBar.nameOf(m.content) or _("Note")
    if m.archived then hint[#hint + 1] = _("archived") end
    self.bar_hint = table.concat(hint, " \u{00B7} ")
    if not Touch.on() then
        -- (no touch screen: the note's name and that line, as on the others; the keys are at the foot)
        local bar = NoteBar.build{ width = sw, height = h, title = self.bar_title, hint = self.bar_hint,
            note = Touch.keys() and _("M more") or _("Menu: more") }
        self.bar_buttons = {}
        return bar
    end
    -- (an archived note: Delete, More, and Restore where Edit is)
    local icons, action = {}, { "edit", _("Edit"), function() self:onEdit() end }
    if m.archived then
        action = { "restore", _("Restore"), function() self:onArchive(false) end }
    else
        icons[#icons + 1] = { "pin", m.pinned and "pinned" or "pin", function() self:onPin() end }
        icons[#icons + 1] = { "archive", "archive", function() self:onArchive(true) end }
    end
    icons[#icons + 1] = { "delete", "trash", function() self:onDelete() end }
    icons[#icons + 1] = { "options", "more", function() self:onOptions() end }
    local bar, buttons = NoteBar.build{
        width = sw, height = h, title = self.bar_title, hint = self.bar_hint,
        back = function() self:onClose() end,
        icons = icons,
        action = action,
        tap = function(w, fn)
            local box = InputContainer:new{ dimen = Geom:new{ w = w:getSize().w, h = w:getSize().h }, w }
            box.ges_events = { TapBar = { GestureRange:new{ ges = "tap", range = function() return box.dimen end } } }
            function box:onTapBar() fn(); return true end
            return box
        end,
    }
    self.bar_buttons = buttons
    return bar
end

--- A checklist item or attachment row that a tap picks (as its letter key does).
--- PDF `pdf` of the note as a page at a time (gzreader_pdfview.lua): the
--- page on show (with its writing), `width` wide and `max_h` tall at most,
--- and under it its name, "Page 3 of 32" and ‹ ›. nil when it isn't on the
--- Kindle yet (fetched, then shown) or can't be opened: the attachments'
--- row shows it then.
function NoteView:pdfWidget(pdf, width, max_h)
    local PdfView = require("gzreader_pdfview")
    local path = Memos.filePath(pdf)
    local function again() if not self.closed then self:refresh() end end
    if lfs.attributes(path, "mode") ~= "file" then
        Notes.fetchFile(self.plugin, pdf, again)
        return nil
    end
    self.pdfview = self.pdfview or PdfView.new{ grey = not require("gzreader_colour").enabled() }
    local view = self.pdfview
    local doc, why = view:doc(path)
    if not doc then
        Log.warn("notes: a PDF not shown in the note:", tostring(why))
        return nil
    end
    local key = pdf.name or path
    local count = doc.count
    local n = view:page(key, count)
    local frame_w = Size.border.thin
    local pw, ph = width - 2 * frame_w, max_h - 2 * frame_w
    -- the page: its writing when there's some (that picture is the page with the writing on it), else the PDF's page
    local writing = require("gzreader_pdfmarkup").written(pdf, self.memo.attachments)[n]
    local wpath = writing and Memos.filePath(writing)
    if writing and lfs.attributes(wpath, "mode") ~= "file" then
        Notes.fetchFile(self.plugin, writing, again)
        wpath = nil
    end
    local bb = view:picture(key, (wpath and ("w:" .. wpath) or ("p:" .. n)) .. ":" .. pw .. "x" .. ph, function()
        if wpath then return Sticky.picture(wpath, pw, ph, Notes.DRAWING_GROW) end
        return doc.draw(n, pw, ph)
    end)
    if not bb then return nil end
    local function pick(p)
        self.picks[#self.picks + 1] = p
        return #self.picks
    end
    local function keyIcon(idx, size)
        local letter = idx <= #KEYS and Touch.letter(KEYS[idx])
        return letter and Menu.getItemShortCutIcon(nil, Geom:new{ w = S(size), h = S(size) }, letter, "square") or nil
    end
    -- the page (a tap: its link, or write on it)
    local page_idx = pick({ pdf = pdf, page = n })
    local img = ImageWidget:new{ image = bb, image_disposable = false }
    local framed = FrameContainer:new{ padding = 0, margin = 0, color = Blitbuffer.COLOR_DARK_GRAY,
        bordersize = self.focus == page_idx and Size.border.thick or frame_w, img }
    local page_w
    if Touch.on() then
        local nv = self
        local box = InputContainer:new{ dimen = Geom:new{ w = framed:getSize().w, h = framed:getSize().h }, framed }
        box.ges_events = { TapPdfPage = { GestureRange:new{ ges = "tap", range = function() return box.dimen end } } }
        function box:onTapPdfPage(_arg, ges)
            local d = self.dimen
            local iw, ih = bb:getWidth(), bb:getHeight()
            local fx = ((ges and ges.pos and ges.pos.x or d.x) - d.x - frame_w) / iw
            local fy = ((ges and ges.pos and ges.pos.y or d.y) - d.y - frame_w) / ih
            local links = view:links(path, n, Notes.client(nv.plugin).store.server)
            local what = PdfView.tapAt(links, fx, fy, S(12) / iw, S(12) / ih)
            if what.link then return nv:followPdfLink(pdf, what.link.target, count) end
            return nv:pickIndex(page_idx)
        end
        page_w = box
    else
        local icon = keyIcon(page_idx, 26)
        page_w = icon and HorizontalGroup:new{ align = "top", icon, HorizontalSpan:new{ width = S(8) }, framed } or framed
    end
    -- under it: the PDF's name, the page and ‹ ›
    local face = Font:getFace("cfont", 15)
    local controls = HorizontalGroup:new{ align = "center" }
    local controls_w = 0
    local function put(w)
        controls[#controls + 1] = w
        controls_w = controls_w + w:getSize().w
    end
    local function ctl(text, step)
        local idx = pick({ pdf = pdf, step = step, count = count })
        local enabled = PdfView.turn(n, step, count) ~= n
        if Touch.on() then
            local Button = require("ui/widget/button")
            return put(Button:new{ text = text, width = S(64), bordersize = Size.border.button, radius = S(8), padding = S(2),
                enabled = enabled, text_font_size = 22, show_parent = self,
                callback = function() self:pickIndex(idx) end })
        end
        local icon = keyIcon(idx, 22)
        local tw = TextWidget:new{ text = text, face = Font:getFace("cfont", 22),
            fgcolor = enabled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY }
        return put(FrameContainer:new{ padding = S(3), margin = 0, radius = S(6),
            bordersize = self.focus == idx and Size.border.thick or 0,
            icon and HorizontalGroup:new{ align = "center", icon, HorizontalSpan:new{ width = S(4) }, tw } or tw })
    end
    put(TextWidget:new{ text = PdfView.caption(n, count), face = face, fgcolor = Blitbuffer.COLOR_DARK_GRAY })
    if count > 1 then
        put(HorizontalSpan:new{ width = S(10) })
        ctl("\u{2039}", -1)
        put(HorizontalSpan:new{ width = S(8) })
        ctl("\u{203A}", 1)
    end
    -- (as wide as the page, a narrow one too, so ‹ › sit under its right edge)
    local row_w = math.max(math.min(width, page_w:getSize().w), controls_w + S(120))
    local row = HorizontalGroup:new{ align = "center",
        TextWidget:new{ text = Sticky.ICONS.pdf .. "  ", face = Sticky.iconFace(16) },
        TextWidget:new{ text = pdf.filename or _("PDF"), face = face, max_width = math.max(S(60), row_w - controls_w - S(40)) },
    }
    row[#row + 1] = HorizontalSpan:new{ width = math.max(S(8), row_w - row:getSize().w - controls_w) }
    row[#row + 1] = controls
    row:resetLayout() -- (measured before the last two were added)
    return VerticalGroup:new{ align = "left", page_w, VerticalSpan:new{ width = S(6) }, row }
end

--- A link on a PDF's page in the note, tapped: another page of it turns to
--- that page; a note of your Memos opens; a web or mail address shows as a
--- QR code (Notes.followPdfLink).
function NoteView:followPdfLink(pdf, target, count)
    if target.kind == "page" then
        if self.pdfview and self.pdfview:goTo(pdf.name or Memos.filePath(pdf), target.page, count) then self:refresh() end
        return true
    end
    if target.kind == "memo" then
        Notes.openLinkedNote(self.plugin, target.uid)
        return true
    end
    Notes.followPdfLink(self.plugin, target)
    return true
end

function NoteView:tappable(idx, widget)
    if not Touch.on() then return widget end
    local view = self
    local box = InputContainer:new{ dimen = Geom:new{ w = widget:getSize().w, h = widget:getSize().h }, widget }
    box.ges_events = { TapPick = { GestureRange:new{ ges = "tap", range = function() return box.dimen end } } }
    function box:onTapPick() return view:pickIndex(idx) end
    return box
end

function NoteView:refresh()
    self:build()
    UIManager:setDirty(self, "ui")
end

--- The screen turned (auto-rotate, gzreader_rotation.lua): the note laid out again at the new size.
require("gzreader_rotation").follow(NoteView, function(v)
    local vw, vh = require("gzreader_notespane").size()
    v.dimen = Geom:new{ x = 0, y = 0, w = vw, h = vh }
    v:build()
end)

function NoteView:onPageDown()
    if self.scroller and self.scroller._scrollBy then self.scroller:_scrollBy(0, math.floor(self.scroller.dimen.h * 0.8)) end
    UIManager:setDirty(self, "ui")
    return true
end

function NoteView:onPageUp()
    if self.scroller and self.scroller._scrollBy then self.scroller:_scrollBy(0, -math.floor(self.scroller.dimen.h * 0.8)) end
    UIManager:setDirty(self, "ui")
    return true
end

function NoteView:onPick(_arg, key)
    local idx
    for i, k in ipairs(KEYS) do if key and key.key == k then idx = i end end
    return self:pickIndex(idx)
end

function NoteView:pickIndex(idx)
    local pick = idx and self.picks[idx]
    if not pick then return true end
    if pick.check then
        self.memo.content = Sticky.toggle(self.memo.content, pick.check)
        self.focus = idx
        Notes.saveContent(self.plugin, self.memo)
        self:refresh()
    elseif pick.pdf and pick.step then
        -- ‹ › under a PDF: its page turns
        if self.pdfview and self.pdfview:turn(pick.pdf.name or Memos.filePath(pick.pdf), pick.step, pick.count) then
            if not Touch.on() then self.focus = idx end
            self:refresh()
        end
    elseif pick.pdf then
        -- the PDF's page: write on it there (or open the PDF where the Kindle can't draw)
        if Notes.canMarkUp(self.plugin, self.memo, pick.pdf) then
            Notes.writeOnPdf(self.plugin, self.memo, pick.pdf, pick.page, function()
                if not self.closed then self:refresh() end
            end)
        else
            Notes.openAttachment(self.plugin, pick.pdf)
        end
    elseif pick.att then
        Notes.tapAttachment(self.plugin, self.memo, pick.att)
    elseif pick.tag then
        -- a state of mind item: the notes with its tag
        self:onClose()
        Notes.setFilter(self.plugin, { kind = "tag", value = pick.tag })
    elseif pick.details then
        -- a folded section opens (or folds again) where it is
        self.opened = self.opened or {}
        self.opened[pick.details] = not pick.open
        if not Touch.on() then self.focus = idx end -- (the frame shows where the keys are)
        self:refresh()
    end
    return true
end

function NoteView:onEdit() Notes.edit(self.plugin, self.memo); return true end

function NoteView:onPin()
    local m = self.memo
    if not m.name then info(_("This note isn't in Memos yet; pin it once it's sent."), 3); return true end
    m.pinned = not m.pinned
    Notes.enqueue(self.plugin, { op = "pin", name = m.name, pinned = m.pinned })
    Notes.sendSoon(self.plugin)
    self:refresh()
    return true
end

function NoteView:onOptions()
    local dialog
    local function run(fn) return function() UIManager:close(dialog); fn() end end
    local m = self.memo
    local rows = {}
    if m.archived then
        -- (an archived note: back to the board's notes, or gone for good)
        rows[#rows + 1] = { { text = _("Restore from the archive"), align = "left", callback = run(function() self:onArchive(false) end) } }
    else
        rows[#rows + 1] = { { text = _("Edit"), align = "left", callback = run(function() self:onEdit() end) } }
        rows[#rows + 1] = { { text = m.pinned and _("Unpin") or _("Pin"), align = "left", callback = run(function() self:onPin() end) } }
        rows[#rows + 1] = { { text = _("Archive"), align = "left", callback = run(function() self:onArchive(true) end) } }
    end
    -- (the note on paper, on a printer on the Wi-Fi: gzreader_print.lua)
    local okp, Print = pcall(require, "gzreader_print")
    if okp and Print.available(self.plugin) then
        rows[#rows + 1] = { { text = _("Print…"), align = "left", callback = run(function() Print.ask(self.plugin, _("Note"), nil, function() Print.note(self.plugin, m) end) end) } }
    end
    rows[#rows + 1] = { { text = _("Delete…"), align = "left", callback = run(function() self:onDelete() end) } }
    rows[#rows + 1] = { { text = _("Back to the board"), align = "left", callback = run(function() self:onClose() end) } }
    dialog = Notes.keyedDialog(_("Note"), rows)
    return true
end

--- Archive (or restore) this note, and back to the board, where it's gone from the list.
function NoteView:onArchive(archived)
    if Notes.archive(self.plugin, self.memo, archived) then
        info(archived and _("Archived. Notes → Archived notes shows it.") or _("Restored: it's back with your notes."), 2)
        if not self.closed then self:onClose() end -- (Notes.archive may have closed it already)
    end
    return true
end

function NoteView:onDelete()
    Notes.confirmDelete(self.plugin, self.memo, function() if not self.closed then self:onClose() end end)
    return true
end

function NoteView:onClose()
    self.closed = true
    if self.pdfview then self.pdfview:free(); self.pdfview = nil end
    UIManager:close(self, "full")
    Notes.reloadBoard(true)
    return true
end

--- The PDF a note opens straight onto for writing (Notes.showNote): a note
--- whose words are only its name and tags, with no drawing of its own and
--- one PDF of its own (not a link) — a planner. nil otherwise.
function Notes.pdfToWrite(plugin, memo)
    if not (memo and Notes.canDraw(plugin)) or Notes.ownDrawings(memo)[1] ~= nil then return nil end
    if require("gzreader_newdrawing").parse(memo.content) == nil then return nil end
    local PdfMarkup = require("gzreader_pdfmarkup")
    local found
    for _i, a in ipairs(memo.attachments or {}) do
        if PdfMarkup.isPdf(a) and not a.link then
            if found then return nil end -- (two PDFs: which one isn't clear; the note shows both)
            found = a
        end
    end
    return found
end

--- Open note `memo`. opts.as_note: as a note even when it's a flashcard deck or a planner.
function Notes.showNote(plugin, memo, opts)
    local lock = package.loaded.gzreader_lock
    if lock and lock.guard(function() Notes.showNote(plugin, memo, opts) end) then return end
    Notes._mood_prefix = Notes.journalSettings(plugin).moodTagPrefix
    -- A note that is only a drawing (its name and tags, no words of its own) opens on
    -- its drawing, as a new one does: Done saves and comes back here (the owner, 2026-11-16).
    if memo and Notes.canDraw(plugin) and Notes.ownDrawings(memo)[1] ~= nil
        and require("gzreader_newdrawing").parse(memo.content) ~= nil then
        Log.info("notes: a drawing note opened on its drawing")
        return Notes.edit(plugin, memo, { drawing_note = true })
    end
    -- A planner (a note that is only a PDF: its name and tags) opens on its pages to write on,
    -- as a drawing does (the owner, 2026-12-01); More → Show as a note opens it as below.
    local pdf = not (opts and opts.as_note) and Notes.pdfToWrite(plugin, memo)
    if pdf then
        Log.info("notes: a planner note opened on its pages")
        return Notes.writeOnPdf(plugin, memo, pdf, 1, nil, { show_note = true })
    end
    -- A note tagged #flashcards opens as a deck of cards, with Quiz me (gzreader_flashdeck.lua),
    -- as the Memos fork shows one; More → Show as a note opens it as below.
    if memo and not (opts and opts.as_note) then
        local Deck = require("gzreader_flashdeck")
        local d = Deck.of(memo)
        if d then return Deck.show(plugin, memo, d) end
    end
    local v = NoteView:new{ memo = memo, plugin = plugin }
    require("gzreader_notespane").show(v, "full")
    return v
end

--- The attachment a picture in note `m` shows (src from its Markdown), or
--- nil (a picture from elsewhere on the web).
function Notes.pictureAttachment(m, src)
    local uid = tostring(src):match("/file/attachments/([^/%?]+)")
    if not uid then return nil end
    for _i, a in ipairs(m and m.attachments or {}) do
        if tostring(a.name):match("attachments/(.+)$") == uid then return a end
    end
    return { name = "attachments/" .. uid, filename = tostring(src):match("/file/attachments/[^/]+/([^%?]+)") or "image" }
end

--- Note `m`'s pictures for the formatted editor (gzreader_richedit.lua's
--- `pictures`): their size (read once) and each at the size it shows at
--- (the last one made kept). One not on the Kindle is fetched (Wi-Fi up),
--- then on_ready().
function Notes.editorPictures(plugin, m, on_ready)
    local sizes, made = {}, {}
    local asked = {}
    local function pathOf(src)
        local att = Notes.pictureAttachment(m, src)
        if not att then return nil end
        local path = Memos.filePath(att)
        if lfs.attributes(path, "mode") ~= "file" then
            if not asked[src] then
                asked[src] = true
                Notes.fetchFile(plugin, att, on_ready)
            end
            return nil
        end
        return path
    end
    return {
        size = function(src)
            if sizes[src] == nil then
                local path = pathOf(src)
                if not path then return nil end
                local w, h = Sticky.imageSize(path) -- (read from the file's header)
                if not w then -- (another kind: decoded once to measure it)
                    local bb = Sticky.picture(path, 1e6, 1e6)
                    if bb then w, h = bb:getWidth(), bb:getHeight(); bb:free() end
                end
                sizes[src] = w and { w, h } or false
            end
            if sizes[src] then return sizes[src][1], sizes[src][2] end
        end,
        bb = function(src, w, h)
            local key = w .. "x" .. h
            local had = made[src]
            if had and had.key == key then return had.bb end
            local path = pathOf(src)
            local bb = path and Sticky.picture(path, w, h, 50)
            if had and had.bb then had.bb:free() end
            made[src] = { key = key, bb = bb }
            return bb
        end,
        free = function()
            for _src, x in pairs(made) do if x.bb then x.bb:free() end end
            made = {}
        end,
    }
end

--- A picture's width here for its size in Memos (Sticky.pictureWidth).
Notes.pictureWidth = Sticky.pictureWidth
--- A picture shown at its own width: no taller than this (a screenful, less the top bar).
function Notes.ownPictureMaxH() return math.floor(select(2, require("gzreader_notespane").size()) * 0.85) end

--- A picture in a note (src from its Markdown): an ImageWidget, or nil while
--- it's being fetched (on_ready() runs when it's here). `width`: the size
--- set in Memos (CSS pixels, Sticky.altSize): shown that wide (Notes.pictureWidth),
--- enlarged if need be; "own": none set, so as Memos shows it, the file's own
--- width in CSS pixels (as wide a share of the page as of Memos' column; a
--- small picture was a thumbnail beside sized ones: the owner, 2026-11-17),
--- at most the page's height; else as big as fits, only shrunk.
function Notes.pictureFor(plugin, m, src, max_w, max_h, on_ready, width)
    local att = Notes.pictureAttachment(m, src)
    if not att then return nil end -- a picture from elsewhere on the web: not fetched
    local path = Memos.filePath(att)
    if lfs.attributes(path, "mode") ~= "file" then
        Notes.fetchFile(plugin, att, on_ready)
        return TextWidget:new{ text = _("(picture: downloading…)"), face = Font:getFace("cfont", 15), fgcolor = Blitbuffer.COLOR_DARK_GRAY }
    end
    if width == "own" then
        local own_w = Notes.picSize(path)
        local want = own_w and Notes.pictureWidth(own_w, max_w)
        local bb = want and Sticky.picture(path, math.max(1, want - 2 * Size.border.thin), Notes.ownPictureMaxH(), 50)
            or Sticky.picture(path, max_w, max_h)
        if not bb then return nil end
        return FrameContainer:new{ padding = 0, bordersize = Size.border.thin, ImageWidget:new{ image = bb, image_disposable = true } }
    end
    local want = Notes.pictureWidth(width, max_w)
    local bb
    if want then
        bb = Sticky.picture(path, math.max(1, want - 2 * Size.border.thin), math.max(max_h, Screen:getHeight()), 50) -- (its frame in the width)
    else
        bb = Sticky.picture(path, max_w, max_h)
    end
    if not bb then return nil end
    return FrameContainer:new{ padding = 0, bordersize = Size.border.thin, ImageWidget:new{ image = bb, image_disposable = true } }
end

--- `att`'s file on the Kindle: downloaded first when it isn't here yet
--- (Wi‑Fi), then `fn(path)`. Kept on the Kindle afterwards.
function Notes.withAttachment(plugin, att, fn)
    local path = Memos.filePath(att)
    if lfs.attributes(path, "mode") == "file" then
        pcall(lfs.touch, path) -- used now: kept longest when space runs short
        return fn(path)
    end
    require("gzreader_net").run(function()
        -- (said until it's here: with a timeout of 0 it was put away the moment it was shown)
        local busy = require("gzreader_noticebar").message(InfoMessage, { text = T(_("Downloading %1…"), att.filename or "") })
        UIManager:show(busy)
        require("gzreader_async").run(Notes.client(plugin), function(c) return c:download(att, path) end, function(got, err)
            UIManager:close(busy)
            if got then Notes.pruneFiles(plugin, path); fn(path) else info(describe(err)) end
        end, "notes: attachment")
    end, { reason = "a note's attachment" })
end

--- Open an attachment: PDFs and other documents in the reader, pictures in
--- the image viewer. Downloaded once and kept on the Kindle.
function Notes.openAttachment(plugin, att)
    if att.link then return info(T(_("This attachment is a link:\n%1"), att.link)) end
    return Notes.withAttachment(plugin, att, function(path)
        -- (a voice note: listened to here, gzreader_voiceplay.lua)
        if tostring(att.type):match("^audio/") then
            return require("gzreader_voiceplay").play(path, { title = att.filename, name = att.filename })
        end
        if tostring(att.type):match("^image/") then
            local ImageViewer = require("ui/widget/imageviewer")
            local RenderImage = require("ui/renderimage")
            local bb = RenderImage:renderImageFile(path, false)
            if not bb then return info(_("Couldn't show this picture.")) end
            return UIManager:show(ImageViewer:new{ image = bb, image_disposable = true, with_title_bar = false, fullscreen = true })
        end
        local DocumentRegistry = require("document/documentregistry")
        if not DocumentRegistry:hasProvider(path) then
            return info(T(_("The Kindle can't open %1 files."), (att.filename or ""):match("%.(%w+)$") or att.type or "?"))
        end
        require("apps/reader/readerui"):showReader(path)
    end)
end

--- Write on a PDF: on touch Kindles that draw (Memos over Wi‑Fi), a note
--- that's in Memos.
function Notes.canMarkUp(plugin, memo, att)
    return memo ~= nil and memo.name ~= nil and not att.link and require("gzreader_pdfmarkup").isPdf(att)
        and Notes.canDraw(plugin)
end

--- A tap on an attachment: a PDF asks Open or Write on it (where it can be
--- written on); writing on one of the note's PDFs opens that PDF on its page;
--- anything else opens.
function Notes.tapAttachment(plugin, memo, att)
    local pdf, page = Notes.writingOf(memo, att)
    if pdf and Notes.canMarkUp(plugin, memo, pdf) then return Notes.writeOnPdf(plugin, memo, pdf, page) end
    if not Notes.canMarkUp(plugin, memo, att) then return Notes.openAttachment(plugin, att) end
    local dialog
    dialog = require("ui/widget/buttondialog"):new{ title = att.filename or _("PDF"), buttons = {
        { { text = _("Open"), align = "left", callback = function()
            UIManager:close(dialog); Notes.openAttachment(plugin, att)
        end } },
        { { text = _("Write on it"), align = "left", callback = function()
            UIManager:close(dialog); Notes.writeOnPdf(plugin, memo, att)
        end } },
    } }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    UIManager:show(dialog)
    return dialog
end

--- Write on a PDF, as the Memos fork's "Write on it": the drawing screen with
--- every page of the PDF (each made when it's first shown), the writing
--- already on it brought back (downloaded first when it isn't on the Kindle).
--- Done saves the pages written on straight to the note (Notes.saveWriting).
--- `page`: the page shown first (1); `after()`: run once the drawing screen closes.
--- opts.show_note: its ⋮ has Show as a note (a planner opened straight from the board),
--- which saves and opens the note itself.
function Notes.writeOnPdf(plugin, memo, att, page, after, opts)
    local lock = package.loaded.gzreader_lock
    if lock and lock.guard(function() Notes.writeOnPdf(plugin, memo, att, page, after, opts) end) then return end
    local PdfMarkup = require("gzreader_pdfmarkup")
    local written = {}
    for _n, a in pairs(PdfMarkup.written(att, memo.attachments)) do written[#written + 1] = a end
    -- (the writing's pictures, one after the other: each is a drawing file kept on the Kindle)
    local function fetch(i, done)
        if i > #written then return done() end
        return Notes.withAttachment(plugin, written[i], function() return fetch(i + 1, done) end)
    end
    return Notes.withAttachment(plugin, att, function(path)
        return fetch(1, function()
            -- (where drawings wait to be sent: the pictures made on the way, removed after)
            local dir = require("gzreader_places").notes("drawings", require("datastorage"):getSettingsDir() .. "/gzreader-drawings")
            lfs.mkdir(dir)
            local pages, close, count = PdfMarkup.sheet(path, att, memo.attachments, dir, Notes.client(plugin).store.server)
            if not pages then
                Log.warn("notes: PDF not opened for writing:", tostring(close))
                return info(PdfMarkup.message(close), 4)
            end
            Log.info("notes: writing on a PDF of", count, "page(s),", #written, "with writing already")
            return require("gzreader_drawscreen").show{
                plugin = plugin,
                pages = pages,
                start = math.max(1, math.min(tonumber(page) or 1, count)),
                title = att.filename,
                sheet = { pdf = att, close = close,
                    open_link = function(target, screen) return Notes.followPdfLink(plugin, target, screen) end },
                immich = Touch.on() and #require("gzreader_immichpick").sources(plugin) > 0 and plugin or nil,
                show_note = opts and opts.show_note or nil,
                on_done = function(res)
                    local next_ = res and res.after
                    if res then res.after = nil end
                    Notes.saveWriting(plugin, memo, att, res)
                    if after then after() end
                    if next_ == "note" then Notes.showNote(plugin, memo, { as_note = true }) end
                end,
                on_cancel = function() if after then after() end end,
            }
        end)
    end)
end

--- A PDF's link to a note or an address, tapped while writing on it
--- (gzreader_drawscreen:followLink): a note of your Memos opens once your
--- writing is saved (Done); a web or mail address shows as a QR code to open
--- on a phone, the writing left as it is.
function Notes.followPdfLink(plugin, target, screen)
    if target.kind == "url" then
        local QRMessage = require("ui/widget/qrmessage")
        local qr = QRMessage:new{ text = target.url, width = Screen:getWidth(), height = Screen:getHeight() }
        UIManager:show(qr)
        return qr
    end
    if target.kind ~= "memo" then return false end
    local dialog
    dialog = require("ui/widget/buttondialog"):new{ title = _("This link opens a note."), buttons = {
        { { text = _("Save my writing and open it"), align = "left", callback = function()
            UIManager:close(dialog)
            if screen and not screen._closed then screen:done() end
            Notes.openLinkedNote(plugin, target.uid)
        end } },
        { { text = _("Stay here"), align = "left", callback = function() UIManager:close(dialog) end } },
    } }
    UIManager:show(dialog)
    return dialog
end

--- Opens note `memos/<uid>`: from the notes on the Kindle, else asked of Memos.
function Notes.openLinkedNote(plugin, uid)
    local lock = package.loaded.gzreader_lock
    if lock and lock.guard(function() Notes.openLinkedNote(plugin, uid) end) then return end
    local name = "memos/" .. tostring(uid)
    for _i, m in ipairs(Notes.notes or {}) do
        if m.name == name then return Notes.showNote(plugin, m) end
    end
    require("gzreader_net").run(function()
        require("gzreader_async").run(Notes.client(plugin), function(c) return c:get(name) end, function(got, err)
            if type(got) == "table" and got.name then return Notes.showNote(plugin, Memos.slim(got)) end
            Log.warn("notes: a linked note not found:", tostring(err))
            info(_("That note isn't in your Memos (or can't be reached now)."), 3)
        end, "notes: a linked note")
    end, { reason = "a note a PDF links to" })
end

--- Done on a PDF's pages (`res`: the drawing screen's pages): each page
--- written on sent as its drawing (over its earlier writing; a page rubbed
--- out: taken off), then put right after the PDF in page order, as the
--- Memos fork keeps them. A page of your own added there is a drawing of the note.
function Notes.saveWriting(plugin, memo, pdf, res)
    local PdfMarkup = require("gzreader_pdfmarkup")
    local list = {}
    for _i, d in ipairs(res or {}) do
        if d.removed and d.att then list[#list + 1] = { att = d.att, removed = true }
        elseif d.changed and d.path then list[#list + 1] = { att = d.att, path = d.path, filename = d.filename } end
    end
    if #list == 0 then return end
    Notes.saveDrawings(plugin, memo, list)
    -- the writing in page order, right after the PDF (in Memos, and here at once)
    local pages = {}
    for n, a in pairs(PdfMarkup.written(pdf, memo.attachments)) do pages[#pages + 1] = { n = n, file = a.filename } end
    table.sort(pages, function(x, y) return x.n < y.n end)
    local files = {}
    for i, p in ipairs(pages) do files[i] = p.file end
    if #files > 0 then
        Notes.enqueue(plugin, { op = "pdforder", name = memo.name, pdf = pdf.name, files = files })
        local names = PdfMarkup.order(memo.attachments, pdf.name, files)
        if names then
            local by = {}
            for _i, a in ipairs(memo.attachments) do by[a.name] = a end
            local sorted = {}
            for i, n in ipairs(names) do sorted[i] = by[n] end
            memo.attachments = sorted
        end
        Notes.sendSoon(plugin)
    end
    -- The board under the drawing screen (a planner opens on its pages straight from it): drawn again now, with
    -- what was written, as a note's edit does when it's saved. Nothing else draws it again before the screen does.
    if Notes.board and not Notes.board._gz_closed then
        local ok, err = pcall(Notes.reloadBoard, true)
        if not ok then Log.warn("notes: the board not drawn again after writing on a PDF:", tostring(err)) end
    end
    Log.info("notes: writing on a PDF saved,", #list, "page(s) changed,", #files, "with writing")
end

---------------------------------------------------------------- saving

--- Save a note's new text (queued; sent now when possible). `visibility`:
--- only when it changed; `space` too ("spaces/…", or "" for none).
function Notes.saveContent(plugin, memo, visibility, space)
    memo.tags = Notes.tagsIn(memo.content)
    if visibility then memo.visibility = visibility end
    if space then memo.space = space ~= "" and space or nil end
    if memo.name then
        local q = { op = "update", name = memo.name, content = memo.content }
        -- an earlier, unsent change of who can see it, or of its space, stays
        for _i, old in ipairs(plugin.store.memos.queue or {}) do
            if old.op == "update" and old.name == memo.name then
                if old.visibility then q.visibility = old.visibility end
                if old.space then q.space = old.space end
            end
        end
        q.visibility = visibility or q.visibility
        q.space = space or q.space
        -- (Memos moves a note between spaces only with its visibility said too)
        if q.space and not q.visibility then q.visibility = memo.visibility or "PRIVATE" end
        Notes.enqueue(plugin, q)
    elseif memo.local_id then
        -- not in Memos yet: change the queued new note instead
        for _i, q in ipairs(plugin.store.memos.queue or {}) do
            if q.id == memo.local_id then
                q.content = memo.content
                if visibility then q.visibility = visibility end
                if space then q.space = space ~= "" and space or nil end
            end
        end
        plugin:save()
    end
    memo.pending = true
    Notes.sendSoon(plugin)
end

Notes.SYNC_EVERY = 300 -- s: opening the tab syncs at most this often (changes waiting: always)

--- Sync when the tab opens: quietly (Wi-Fi only when needed turns it on and
--- off again after a minute unused), unless it synced in the last 5 minutes
--- and nothing is waiting to be sent. Browsing itself never needs Wi-Fi.
function Notes.syncOnOpen(plugin)
    local queued = #((plugin.store.memos or {}).queue or {})
    if queued == 0 and Notes.last_sync and os.time() - Notes.last_sync < Notes.SYNC_EVERY then return end
    require("gzreader_net").run(function()
        Notes.refresh(plugin, function(_ok, err)
            Notes.reloadBoard(true) -- the notes, or why they didn't load
            if err == "unauthorized" then info(describe(err)) end
        end)
    end, { quiet = true, reason = "notes" })
end

--- Send a change (new note, edit, tick, pin) a moment after it's made:
--- turns Wi-Fi on for it (quietly) when Wi-Fi only when needed is on. Without
--- a connection it waits in the queue for the next sync. With the notes
--- never loaded (a quick note from a book), only the change is sent.
function Notes.sendSoon(plugin)
    if Notes.send_scheduled then return end
    Notes.send_scheduled = true
    UIManager:scheduleIn(2, function()
        Notes.send_scheduled = false
        local send_only = Notes.notes == nil
        require("gzreader_net").run(function()
            Notes.refresh(plugin, function(ok) if ok then Notes.reloadBoard(true) end end, { send_only = send_only })
        end, { quiet = true, reason = "a note changed" })
    end)
end

--- Your default space (Settings → Notes → Default space), when it's still
--- one of yours; nil: none.
function Notes.defaultSpace(plugin)
    local name = plugin and plugin.store.memos and plugin.store.memos.default_space
    if type(name) ~= "string" or name == "" then return nil end
    for _i, sp in ipairs(Notes.spaces(plugin) or {}) do
        if sp.name == name then return name end
    end
    return nil
end

--- The space a new note starts in: the one the board is showing, if any;
--- else your default space. (A journal entry goes to the journal space set
--- in Memos' journal settings instead: Notes.journalSpace.)
function Notes.newNoteSpace(plugin)
    local f = Notes.filter
    if f.kind == "space" and f.value ~= "" then return f.value end
    return Notes.defaultSpace(plugin)
end

--- New note (memo nil) or edit one: the full-page editor, or with
--- opts.floating a window over the screen (the quick panel's Quick note).
--- opts.on_created(): after a new note was saved (queued).
function Notes.edit(plugin, memo, opts)
    local lock = package.loaded.gzreader_lock
    if lock and lock.guard(function() Notes.edit(plugin, memo, opts) end) then return end
    local NoteEditor = require("gzreader_noteeditor")
    local show = opts and opts.floating and NoteEditor.showFloating or NoteEditor.show
    show{
        plugin = plugin,
        memo = memo,
        tags = Notes.allTags(plugin),
        -- (a note without tags: Memos' AI suggests some as it's saved, when it can and it's wanted)
        suggest_tags = Notes.tagSuggester(plugin),
        spaces = Notes.spaces(plugin),
        space = (memo == nil) and Notes.newNoteSpace(plugin) or nil, -- (an edit: the note's own)
        space_title = function(name) return Notes.spaceTitle(plugin, name) end,
        can_draw = Notes.canDraw(plugin),
        -- the Photos chip: when a way to Immich is set up (the Memos fork's or GZreader's)
        -- (not for a note still waiting to go to Memos: its photos need its name there)
        immich = Touch.on() and not (memo and not memo.name) and #require("gzreader_immichpick").sources(plugin) > 0 and plugin or nil,
        -- the note's photos (attached, not drawings): shown in the editor, to remove or put in the text
        photo_atts = memo and memo.name and Notes.photos(memo) or nil,
        -- the formatted page shows the note's pictures (sized there with their pull tabs)
        -- (a new note too: a photo put in its text from Immich is on the Kindle already)
        pictures = function(on_ready) return Notes.editorPictures(plugin, memo or { attachments = {} }, on_ready) end,
        -- an edit of a note with drawings: Edit opens them (Done goes back to the text);
        -- Draw (a new note): a page to draw on at once. (Writing on its PDFs isn't among
        -- them: it opens on its PDF, Notes.writeOnPdf.)
        drawing_atts = memo and Notes.ownDrawings(memo) or nil,
        -- Pages supplied by drawing recovery or a book's Mark up action.
        markup_pages = memo == nil and opts and opts.markup_pages or nil,
        draft_id = memo == nil and opts and opts.draft_id or nil,
        draft_title = memo == nil and opts and opts.draft_title or nil,
        open_drawing = ((memo ~= nil and Notes.ownDrawings(memo)[1] ~= nil) or (memo == nil and opts and (opts.draw or opts.markup_pages)))
            and Notes.canDraw(plugin),
        -- Draw (a new note): after Done, the New drawing window (title, tags, Save)
        new_drawing = memo == nil and opts and opts.draw or nil,
        -- a book's page marked up: its name (the book and chapter); Done saves it with the top bar's tags
        markup_title = memo == nil and opts and opts.markup_title or nil,
        -- (the quick note on a pen Kindle: opened on its sticky note to write on)
        draw_first = memo == nil and opts and opts.floating and opts.draw_first or nil,
        -- a note that's only a drawing, tapped: its drawing screen, named and tagged there; Done saves and closes
        drawing_note = memo ~= nil and opts and opts.drawing_note or nil,
        on_save = function(content, visibility, vis_changed, space, space_changed, drawings, photos, atts)
            atts = atts or {}
            if memo then
                memo.content = content
                Notes.saveContent(plugin, memo, vis_changed and visibility or nil, space_changed and (space or "") or nil)
                if drawings then Notes.saveDrawings(plugin, memo, drawings) end
                if photos then Notes.addPhotos(plugin, memo, photos) end
                -- photos put in the text here are the note's already (sent when picked); removed ones go
                for _i, a in ipairs(atts.added or {}) do
                    local have = false
                    for _j, x in ipairs(memo.attachments or {}) do if x.name == a.name then have = true end end
                    if not have then memo.attachments = memo.attachments or {}; table.insert(memo.attachments, 1, a) end
                end
                Notes.dropAttachments(plugin, memo, atts.drop)
            else
                local list = {}
                for _i, d in ipairs(drawings or {}) do
                    if d.path then list[#list + 1] = { path = d.path, filename = d.filename } end
                end
                local order
                if #list > 1 then
                    order = {}
                    for i, d in ipairs(list) do order[i] = d.filename end
                end
                -- photos from Immich go after the drawings (attachments, not pages)
                for _i, f in ipairs(photos or {}) do list[#list + 1] = { path = f.path, filename = f.filename, type = f.type } end
                if photos then Log.info("notes: a new note with", #photos, "photo(s) from Immich") end
                -- photos put in the text: sent when picked, the note is made with them (Memos wants a
                -- picture in a note's text to be one of its attachments)
                local link = {}
                for _i, a in ipairs(atts.added or {}) do link[#link + 1] = a.name end
                local q = Notes.enqueue(plugin, { op = "create", content = content, visibility = visibility or "PRIVATE",
                    space = space, drawings = #list > 0 and list or nil, order = order })
                if #link > 0 then q.attachments = link; plugin:save() end -- (made with them)
                if #list > 0 then
                    Notes.showDrawingNow(q)
                    Log.info("notes: a new note with", #list, "drawing(s) queued")
                end
                if #link > 0 then Log.info("notes: a new note with", #link, "photo(s) in its text") end
                Notes.dropAttachments(plugin, nil, atts.drop)
                -- (notes not loaded yet, e.g. a quick note from a book: the
                -- board loads the kept ones later and shows the queued note then)
                if Notes.notes then
                    local shown = Notes.queuedAttachments(q)
                    for _i, a in ipairs(atts.added or {}) do shown[#shown + 1] = a end
                    table.insert(Notes.notes, 1, { local_id = q.id, content = content, tags = Notes.tagsIn(content),
                        created = os.date("!%Y-%m-%dT%H:%M:%SZ"), attachments = shown, pinned = false,
                        pending = true, visibility = q.visibility, space = q.space })
                end
                Notes.sendSoon(plugin)
                if opts and opts.on_created then opts.on_created() end
            end
            Notes.reloadBoard(true)
            for _i, w in ipairs(UIManager._window_stack or {}) do
                if w.widget.memo == memo and w.widget.refresh and memo then w.widget:refresh() end
            end
        end,
    }
end

--- A new note with `content` (and `drawings`, { path, filename } each, in
--- order), queued for Memos and shown on the board at once.
--- A journal entry's place ({ lat, lon, name }) as Memos keeps a note's
--- location ({ placeholder, latitude, longitude }), or nil.
function Notes.locationOf(place)
    if type(place) ~= "table" or type(place.lat) ~= "number" or type(place.lon) ~= "number" then return nil end
    return { placeholder = type(place.name) == "string" and place.name or "", latitude = place.lat, longitude = place.lon }
end

function Notes.addNote(plugin, content, visibility, space, drawings, location)
    local list = {}
    for _i, d in ipairs(drawings or {}) do
        if d.path then list[#list + 1] = { path = d.path, filename = d.filename } end
    end
    local order
    if #list > 1 then
        order = {}
        for i, d in ipairs(list) do order[i] = d.filename end
    end
    local q = Notes.enqueue(plugin, { op = "create", content = content, visibility = visibility or "PRIVATE", space = space,
        drawings = #list > 0 and list or nil, order = order, location = location })
    if #list > 0 then Notes.showDrawingNow(q) end
    if Notes.notes then
        table.insert(Notes.notes, 1, { local_id = q.id, content = content, tags = Notes.tagsIn(content),
            created = os.date("!%Y-%m-%dT%H:%M:%SZ"), attachments = Notes.queuedAttachments(q), pinned = false,
            pending = true, visibility = q.visibility, space = q.space })
    end
    Notes.sendSoon(plugin)
    Notes.reloadBoard(true)
    return q
end

--- Your journal settings: the ones the last sync brought from a Memos with
--- journaling mode, or the defaults (stock Memos: entries are ordinary notes
--- with tags there too).
function Notes.journalSettings(plugin)
    local Journal = require("gzreader_journal")
    return Journal.settings(plugin.store.memos and plugin.store.memos.journal)
end

--- The space journal entries go to: the one set in Memos' journal settings,
--- when it's still one of yours.
function Notes.journalSpace(plugin)
    local space = Notes.journalSettings(plugin).space
    if space == "" then return nil end
    for _i, sp in ipairs(Notes.spaces(plugin) or {}) do
        if sp.name == space then return space end
    end
    return nil
end

--- Journal (a button; J): a journal entry, as Memos' journaling mode makes
--- them (gzreader_journalscreen.lua): how you felt, what you did, a prompt
--- to write about. Saved as a private note with its mood and activities as
--- tags, in your journal space if you have one.
function Notes.journal(plugin)
    local lock = package.loaded.gzreader_lock
    if lock and lock.guard(function() Notes.journal(plugin) end) then return end
    if not Notes.client(plugin):isConnected() then return Notes.showConnect(plugin) end
    return require("gzreader_journalscreen").show{
        plugin = plugin,
        settings = Notes.journalSettings(plugin),
        on_save = function(content, drawings, place)
            -- (its place: the note's own location in Memos, as the web's journal sets it)
            Notes.addNote(plugin, content, "PRIVATE", Notes.journalSpace(plugin), drawings, Notes.locationOf(place))
            Log.info("notes: a journal entry queued", drawings and (#drawings .. " drawing(s)") or "")
            info(require("gzreader_net").usb and _("Journal entry saved. It goes to Memos at the next sync with your computer.")
                or _("Journal entry saved."), 2)
        end,
    }
end

--- The quick panel's Quick note tile: a new note in a window over whatever
--- is on the screen (a book, Home, Settings), which stays visible around it.
--- Save queues it and sends it in the background; closing the editor leaves
--- you where you were.
function Notes.quickNote(plugin)
    local lock = package.loaded.gzreader_lock
    if lock and lock.guard(function() Notes.quickNote(plugin) end) then return end
    if not Notes.client(plugin):isConnected() then return Notes.showConnect(plugin) end
    -- (a pen Kindle: the quick note opens on its sticky note to write on, the owner, 2026-12-01)
    local pen = false
    pcall(function() pen = require("gzreader_sketch").penDevice(require("device")) == true end)
    return Notes.edit(plugin, nil, { floating = true, draw_first = pen or nil, on_created = function()
        info(require("gzreader_net").usb and _("Note saved. It goes to Memos at the next sync with your computer.")
            or _("Note saved. It goes to Memos as soon as GZreader can reach it."), 3)
    end })
end

---------------------------------------------------------------- filters

--- A dialog of `rows` (a row that's `false` is left out) with letter keys.
function Notes.keyedDialog(title, rows)
    local list = {}
    for _i, row in ipairs(rows) do if row then list[#list + 1] = row end end
    local dialog = ButtonDialog:new{ title = title, buttons = list }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    UIManager:show(dialog)
    return dialog
end

--- Your tags, most used first: from the notes loaded, or (notes not loaded,
--- e.g. a quick note from a book) from the counts Memos sent at the last sync.
function Notes.countTags(notes)
    local count = {}
    for _i, m in ipairs(notes or {}) do
        for _j, t in ipairs(m.tags or {}) do count[t] = (count[t] or 0) + 1 end
    end
    return count
end

--- Your tags, most used first: { { tag, count } }. From the list kept at the
--- last sync (Memos' own count of every note, or counted from the notes it
--- sent), so it's whole while the board shows one tag's notes and there
--- without a connection; tags of notes not yet sent are added.
function Notes.allTags(plugin)
    local saved = plugin and plugin.store and plugin.store.memos and plugin.store.memos.tag_counts
    local count = {}
    local kept = false
    if type(saved) == "table" then
        for t, n in pairs(saved) do
            if type(t) == "string" then count[t] = tonumber(n) or 0; kept = true end
        end
    end
    if not kept then
        -- (never synced with this version: from the notes there are; all of them unless a filter's answer is shown)
        count = Notes.countTags(Notes.notes)
    else
        for _i, m in ipairs(Notes.notes or {}) do
            if m.pending and m.local_id then
                for _j, t in ipairs(m.tags or {}) do count[t] = (count[t] or 0) + 1 end
            end
        end
    end
    local list = {}
    for t, n in pairs(count) do list[#list + 1] = { tag = t, count = n } end
    table.sort(list, function(a, b) if a.count ~= b.count then return a.count > b.count end return a.tag < b.tag end)
    return list
end

local function allPlaces()
    local count = {}
    for _i, m in ipairs(Notes.notes or {}) do
        if m.place then count[m.place] = (count[m.place] or 0) + 1 end
    end
    local list = {}
    for p, n in pairs(count) do list[#list + 1] = { place = p, count = n } end
    table.sort(list, function(a, b) return a.count > b.count end)
    return list
end

--- Show the notes for a filter (a tag chip, Filter, search). At once from
--- the notes kept on the Kindle, picked out here; then Memos is asked (Wi-Fi
--- turned on for it when it's only on when needed), since it may have older
--- notes than the Kindle keeps. When Memos can't be reached the kept notes
--- stay, without a message: they're what there is.
function Notes.setFilter(plugin, f)
    Notes.filter = f
    Notes.loadCache(plugin)
    Notes.reloadBoard(false)
    local Net = require("gzreader_net")
    if Net.usb or not Notes.client(plugin):isConnected() then return end
    local asked = f
    Net.run(function()
        Notes.refresh(plugin, function(ok, err)
            if Notes.filter ~= asked then return end -- (another filter since: its own answer comes)
            if ok then
                Notes.reloadBoard(false)
                -- (words found nowhere: the same by meaning, when Memos can)
                if f.kind == "search" and #Notes.visible() == 0 then Notes.offerMeaning(plugin, f.value) end
            elseif err == "unauthorized" then
                info(describe(err), 3)
            elseif f.kind == "meaning" then
                -- (shown meanwhile: the kept notes with its words)
                info(err == "http_429" and _("Memos' AI search has been asked too often this hour. Try again later.")
                    or T(_("Memos' AI search didn't answer (%1). These are the kept notes with its words."), describe(err)), 4)
            else
                Log.info("notes: filter shown from the kept notes:", tostring(err))
            end
        end)
    end, { quiet = true, reason = "notes filter" })
end

local function count(n) return n == 1 and _("1 note") or T(_("%1 notes"), n) end

local function listPicker(title, entries, on_pick)
    local items = {}
    for _i, e in ipairs(entries) do
        items[#items + 1] = { text = e.text, mandatory = e.mandatory, gz_icon = e.icon, callback = function() on_pick(e) end }
    end
    if #items == 0 then items[1] = { text = _("Nothing here yet."), select_enabled = false } end
    local Rows = require("gzreader_rows")
    Rows.mark(items)
    local menu
    menu = Menu:new{ title = title, item_table = items, covers_fullscreen = true, is_borderless = true, is_popout = false,
        title_bar_fm_style = true, name = "gz_notes_picker", -- (a name: no tab bar)
        onMenuSelect = function(_m, item)
            if item.callback then UIManager:close(menu); item.callback() end
            return true
        end }
    menu.key_events.LeftButtonTap = nil
    menu.key_events.GzClose = { { "Menu" } }
    menu.onGzClose = function() UIManager:close(menu); return true end
    Rows.apply(menu)
    UIManager:show(menu)
    return menu
end

--- Whether to offer spaces (Filter → Space…): your Memos has them, or a
--- note is in one.
function Notes.spacesShown(plugin)
    if Notes.spaces(plugin) then return true end
    for _i, m in ipairs(Notes.notes or {}) do if m.space then return true end end
    return false
end

--- Filter → Space…: No space, then your spaces (with how many notes are in
--- each of those shown now).
function Notes.spaceEntries(plugin)
    local n, none, seen = {}, 0, {}
    for _i, m in ipairs(Notes.notes or {}) do
        if m.space then n[m.space] = (n[m.space] or 0) + 1 else none = none + 1 end
    end
    local entries = { { text = _("No space"), mandatory = none > 0 and count(none) or nil, value = "", icon = "name:document" } }
    local function add(name, title)
        if seen[name] then return end
        seen[name] = true
        entries[#entries + 1] = { text = title, mandatory = n[name] and count(n[name]) or nil, value = name, icon = "name:folder" }
    end
    for _i, sp in ipairs(Notes.spaces(plugin) or {}) do add(sp.name, sp.title) end
    -- (a note in a space not in the list yet)
    for _i, m in ipairs(Notes.notes or {}) do if m.space then add(m.space, Notes.spaceTitle(plugin, m.space)) end end
    return entries
end

function Notes.showSpaceFilter(plugin)
    return listPicker(_("Filter by space"), Notes.spaceEntries(plugin), function(e)
        Notes.setFilter(plugin, { kind = "space", value = e.value, label = e.text })
    end)
end

function Notes.showFilter(plugin)
    local dialog
    local function pick(fn) return function() UIManager:close(dialog); fn() end end
    local cur = Notes.filter.kind
    local function mark(kind, text) return text .. (cur == kind and "  \u{2713}" or "") end
    dialog = Notes.keyedDialog(_("Show notes"), {
        { { text = mark("all", _("All notes")), align = "left", callback = pick(function() Notes.setFilter(plugin, { kind = "all" }) end) } },
        { { text = mark("tag", _("Tag…")), align = "left", callback = pick(function() Notes.showTags(plugin) end) } },
        { { text = mark("date", _("Date…")), align = "left", callback = pick(function()
            local rows = {}
            local d2
            for _i, d in ipairs({ { 1, _("Today") }, { 7, _("Last 7 days") }, { 30, _("Last 30 days") }, { 365, _("Last year") } }) do
                rows[#rows + 1] = { { text = d[2], align = "left", callback = function()
                    UIManager:close(d2); Notes.setFilter(plugin, { kind = "date", value = d[1], label = d[2] })
                end } }
            end
            d2 = Notes.keyedDialog(_("Notes from"), rows)
        end) } },
        { { text = mark("place", _("Place…")), align = "left", callback = pick(function()
            local entries = {}
            for _i, p in ipairs(allPlaces()) do
                entries[#entries + 1] = { text = p.place, mandatory = count(p.count), place = p.place, icon = "name:globe" }
            end
            listPicker(_("Filter by place"), entries, function(e) Notes.setFilter(plugin, { kind = "place", value = e.place }) end)
        end) } },
        Notes.spacesShown(plugin) and { { text = mark("space", _("Space…")), align = "left", callback = pick(function()
            Notes.showSpaceFilter(plugin)
        end) } } or false,
        { { text = mark("attachments", _("With attachments")), align = "left", callback = pick(function()
            Notes.setFilter(plugin, { kind = "attachments" })
        end) } },
        { { text = mark("pinned", _("Pinned")), align = "left", callback = pick(function() Notes.setFilter(plugin, { kind = "pinned" }) end) } },
        { { text = mark("drawings", _("Drawings")), align = "left", callback = pick(function() Notes.setFilter(plugin, { kind = "drawings" }) end) } },
        { { text = mark("search", _("Search text…")), align = "left", callback = pick(function() Notes.showSearch(plugin) end) } },
        -- (touch Kindles: the row of buttons has no room for it; keyboard Kindles: M too)
        { { text = _("Memos connection…"), align = "left", callback = pick(function() Notes.showConnection(plugin) end) } },
    })
end

--- Your tags, most used first: pick one to see its notes (G; Filter → Tag).
function Notes.showTags(plugin)
    local lock = package.loaded.gzreader_lock
    if lock and lock.guard(function() Notes.showTags(plugin) end) then return end
    local entries = {}
    for _i, t in ipairs(Notes.allTags(plugin)) do
        entries[#entries + 1] = { text = "#" .. t.tag, mandatory = count(t.count), tag = t.tag, icon = "label" }
    end
    if #entries == 0 then return info(_("No tags yet. A #word in a note is a tag."), 3) end
    return listPicker(_("Filter by tag"), entries, function(e) Notes.setFilter(plugin, { kind = "tag", value = e.tag }) end)
end

--- Search (a button; K): the notes with these words. When Memos' AI search
--- is on, also By meaning (the notes closest in meaning, Memos 26.12) and,
--- with an AI key too, Ask your notes (Notes.askNotes).
function Notes.showSearch(plugin)
    local lock = package.loaded.gzreader_lock
    if lock and lock.guard(function() Notes.showSearch(plugin) end) then return end
    local InputDialog = require("ui/widget/inputdialog")
    local ai = Notes.ai(plugin)
    local d
    local f = Notes.filter
    local buttons = { { { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
        { text = _("Search"), is_enter_default = true, callback = function()
            local q = d:getInputText()
            UIManager:close(d)
            if q ~= "" then Notes.setFilter(plugin, { kind = "search", value = q })
            elseif f.kind == "search" or f.kind == "meaning" then Notes.setFilter(plugin, { kind = "all" }) end
        end } } }
    if ai.semantic_search then
        local row = { { text = _("By meaning"), callback = function()
            local q = d:getInputText()
            UIManager:close(d)
            if q ~= "" then Notes.setFilter(plugin, { kind = "meaning", value = q }) end
        end } }
        if require("gzreader_ai").provider(plugin) then
            row[2] = { text = _("Ask your notes"), callback = function()
                local q = d:getInputText()
                UIManager:close(d)
                if q ~= "" then Notes.askNotes(plugin, q) end
            end }
        end
        table.insert(buttons, 1, row)
    end
    d = InputDialog:new{ title = _("Search notes"),
        description = ai.semantic_search and _("Search finds these words. By meaning finds notes about it (Memos' AI search).") or nil,
        input = (f.kind == "search" or f.kind == "meaning") and f.value or "", buttons = buttons }
    UIManager:show(d)
    d:onShowKeyboard()
    Notes.search_dialog = d
    return d
end

--- A word search found nothing: offer the same words by meaning (when Memos' AI search is on).
function Notes.offerMeaning(plugin, q)
    if not Notes.ai(plugin).semantic_search then return nil end
    local d
    d = ButtonDialog:new{ title = T(_("No notes with \u{201C}%1\u{201D}.\nSearch by meaning instead?"), q), title_align = "center", buttons = {
        { { text = _("Search by meaning"), callback = function() UIManager:close(d); Notes.setFilter(plugin, { kind = "meaning", value = q }) end } },
        { { text = _("Cancel"), callback = function() UIManager:close(d) end } },
    } }
    UIManager:show(d)
    Notes.meaning_offer = d
    return d
end

--- suggest(text, cb(tags or nil)) for the editor, when Memos' AI suggests tags,
--- Settings → Notes → Suggest tags is on and Memos can be reached now (no
--- Wi-Fi: the note's saved as it is, at once); else nil.
function Notes.tagSuggester(plugin)
    if not Notes.ai(plugin).tag_suggestions or Notes.prefs(plugin).suggest_tags == false then return nil end
    local client = Notes.client(plugin)
    if not client:isConnected() or not require("ui/network/manager"):isConnected() then return nil end
    return function(text, cb)
        local known = {}
        for _i, t in ipairs(Notes.allTags(plugin)) do known[#known + 1] = t.tag end
        require("gzreader_async").run(client, function(c) return c:suggestTags(text, known) end, function(tags, err)
            if not tags then Log.info("notes: no tags suggested:", tostring(err)) end
            cb(tags)
        end, "notes: suggest tags")
    end
end

Notes.ASK_NOTES = 8        -- notes Memos' AI search gives the question
Notes.ASK_NOTE_CHARS = 1500 -- of each note's text
Notes.ASK_CHARS = 9000      -- of all of them

--- The question for the AI: the notes (the closest first, each cut short) and what's asked. Pure.
function Notes.askQuestion(question, notes)
    local parts, total = {}, 0
    for i, m in ipairs(notes or {}) do
        local text = tostring(m.content or ""):gsub("%s+$", "")
        if #text > Notes.ASK_NOTE_CHARS then text = text:sub(1, Notes.ASK_NOTE_CHARS):gsub("[\128-\191]*$", ""):gsub("[\192-\255]$", "") .. "…" end
        if total + #text > Notes.ASK_CHARS then break end
        total = total + #text
        local when = tostring(m.created or ""):match("^(%d+%-%d+%-%d+)") or "?"
        parts[#parts + 1] = string.format("<note n=\"%d\" date=\"%s\">\n%s\n</note>", i, when, text)
    end
    return {
        what = "ask your notes",
        system = "You answer questions about the person's own notes. Use only the notes given. When they don't say, say so plainly. "
            .. "Be brief: a few sentences or a short list, plain text without Markdown. Mention which notes you used by their dates.",
        text = table.concat(parts, "\n\n") .. "\n\nQuestion: " .. question,
        max_tokens = 900,
    }, #parts
end

--- Ask your notes: Memos' AI search finds the notes about the question, then
--- your AI key answers it from them. The answer shows with the notes it used
--- (Show these notes: the search by meaning on the board).
function Notes.askNotes(plugin, question)
    local client = Notes.client(plugin)
    local wait = require("gzreader_noticebar").message(InfoMessage, { text = _("Looking through your notes…") })
    UIManager:show(wait)
    require("gzreader_net").run(function()
        require("gzreader_async").run(client, function(c) return c:searchMeaning(question, Notes.ASK_NOTES) end, function(notes, err)
            if not notes then
                UIManager:close(wait)
                return info(err == "http_429" and _("Memos' AI search has been asked too often this hour. Try again later.") or describe(err), 4)
            end
            if #notes == 0 then
                UIManager:close(wait)
                return info(_("Memos found no notes about that."), 3)
            end
            local q, used = Notes.askQuestion(question, notes)
            Log.info("notes: ask your notes,", used, "note(s)")
            require("gzreader_ai").ask(plugin, q, function(answer, why)
                UIManager:close(wait)
                if not answer then return info(T(_("The AI couldn't answer: %1"), tostring(why)), 4) end
                Notes.showAnswer(plugin, question, answer, notes, used)
            end)
        end, "notes: ask")
    end, { reason = "ask your notes" })
end

--- The answer, with the notes it came from.
function Notes.answerText(answer, notes, used)
    local lines = { answer, "", _("From these notes:") }
    for i = 1, math.min(used or #notes, #notes) do
        local m = notes[i]
        local first = tostring(m.content or ""):match("[^\n]+") or ""
        if #first > 70 then first = first:sub(1, 70):gsub("[\128-\191]*$", ""):gsub("[\192-\255]$", "") .. "…" end
        lines[#lines + 1] = "\u{2022} " .. (tostring(m.created or ""):match("^(%d+%-%d+%-%d+)") or "") .. "  " .. first
    end
    return table.concat(lines, "\n")
end

function Notes.showAnswer(plugin, question, answer, notes, used)
    local TextViewer = require("ui/widget/textviewer")
    local v
    v = TextViewer:new{ title = question, text = Notes.answerText(answer, notes, used), justified = false,
        buttons_table = { {
            { text = _("Show these notes"), callback = function()
                UIManager:close(v)
                Notes.setFilter(plugin, { kind = "meaning", value = question })
            end },
            { text = _("Close"), callback = function() UIManager:close(v) end },
        } } }
    UIManager:show(v)
    Notes.answer_view = v
    return v
end

--- Everything the touch buttons do, as a list: Menu on the Kindle 4 (it has
--- no letter keys, so this is how it reaches them); H on a keyboard Kindle,
--- where each row names its key. (New sheet only where drawing is
--- possible, a touch screen: other Kindles open notes with drawings, every
--- page, but don't make or change them.)
function Notes.showMenu(plugin)
    local dialog
    local function run(fn) return function() UIManager:close(dialog); fn() end end
    local keys = Touch.keys()
    local function row(text, key, fn)
        return { { text = (keys and key) and (text .. "  (" .. key .. ")") or text, align = "left", callback = run(fn) } }
    end
    dialog = Notes.keyedDialog(_("Notes"), {
        row(_("New note"), "N", function() Notes.edit(plugin) end),
        Notes.canDraw(plugin) and row(_("Draw"), nil, function() Notes.draw(plugin) end) or false,
        row(_("Journal entry"), "J", function() Notes.journal(plugin) end),
        row(_("Search…"), "K", function() Notes.showSearch(plugin) end),
        row(_("Tags…"), "G", function() Notes.showTags(plugin) end),
        row(Notes.filter.kind == "drawings" and _("All notes (not only drawings)") or _("Only notes with drawings"), "D",
            function() Notes.toggleDrawings(plugin) end),
        Notes.filter.kind ~= "all" and row(_("All notes"), "A", function() Notes.setFilter(plugin, { kind = "all" }) end) or false,
        -- (the archive: only Memos has it, not the kept notes)
        (Notes.filter.kind ~= "archived" and not require("gzreader_net").usb)
            and row(_("Archived notes"), nil, function() Notes.setFilter(plugin, { kind = "archived" }) end) or false,
        row(_("Filter…"), "F", function() Notes.showFilter(plugin) end),
        row(_("Refresh"), "L", function() Notes.refreshNow(plugin) end),
        row(_("Sort…"), "S", function() Notes.showSort(plugin) end),
        row(Notes.fullscreen(plugin) and _("Leave full screen") or _("Full screen: no tab bar"), nil,
            function() Notes.setFullscreen(plugin, not Notes.fullscreen(plugin)) end),
        row(_("Connection…"), "M", function() Notes.showConnection(plugin) end),
    })
    return dialog
end

--- Connection (a button on touch Kindles, M on Kindles with keys): Memos
--- only. New note, Filter, Layout, Sort and Full screen have their own
--- buttons and keys.
function Notes.showConnection(plugin)
    local dialog
    local function run(fn) return function() UIManager:close(dialog); fn() end end
    local client = Notes.client(plugin)
    local store = plugin.store.memos
    local queued = #(store.queue or {})
    dialog = Notes.keyedDialog(store.user and T(_("Memos: %1"), store.user) or _("Memos"), {
        { { text = queued > 0 and T(_("Refresh (%1 changes to send)"), queued) or _("Refresh"), align = "left",
            callback = run(function()
                require("gzreader_net").run(function()
                    Notes.refresh(plugin, function(ok, err)
                        if ok then Notes.reloadBoard(true) else info(describe(err)) end
                    end)
                end, { reason = "notes" })
            end) } },
        { { text = _("Connect again"), align = "left", callback = run(function() Notes.showConnect(plugin, true) end) } },
        { { text = _("Disconnect"), align = "left", enabled = client:isConnected(), callback = run(function()
            local ConfirmBox = require("ui/widget/confirmbox")
            UIManager:show(ConfirmBox:new{
                text = _("Disconnect from Memos?\n\nThe notes kept on this Kindle are removed. Your notes in Memos stay as they are.")
                    .. (queued > 0 and ("\n\n" .. T(_("%1 changes haven't been sent yet and will be lost."), queued)) or ""),
                ok_text = _("Disconnect"),
                ok_callback = function() Notes.disconnect(plugin) end,
            })
        end) } },
    })
    return dialog
end

function Notes.disconnect(plugin)
    plugin.store.memos = {}
    plugin:save()
    os.remove(Memos.cachePath())
    Notes.notes, Notes.filter = nil, { kind = "all" }
    if Notes.board then closeTop(Notes.board) end
    Log.info("notes: disconnected from Memos")
end

---------------------------------------------------------------- connecting

--- Check an address and token, and keep them. Returns ok, err (to show).
function Notes.connect(plugin, server_input, token)
    local server = Memos.normalizeServer(server_input)
    token = (token or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if not server then return false, _("That address doesn't look right.") end
    if token == "" then return false, _("Paste an access token from Memos (Settings → Access Tokens).") end
    local trial = Memos:new{ server = server, token = token }
    local user, err = trial:me()
    local Lan = require("gzreader_lan")
    if not user and err == "unreachable" and Lan.plainRetry(server_input) then
        -- no https:// typed and no HTTPS there: a Memos on the home network (http)
        local plain = server:gsub("^https://", "http://")
        local t2 = Memos:new{ server = plain, token = token }
        local u2, e2 = t2:me()
        if u2 or e2 ~= "unreachable" then trial, user, err, server = t2, u2, e2, plain end
    end
    Log.info("notes: connecting to", server, user and "ok" or ("failed: " .. tostring(err)))
    if not user then
        if err == "unauthorized" then return false, _("Memos didn't accept that access token.") end
        if err == "unreachable" and not server_input:match("^%s*https?://") and not Lan.isPrivate(server) then return false, Lan.noHttpsText() end
        if err == "unreachable" then return false, _("Couldn't reach Memos at that address.") end
        return false, T(_("That doesn't look like a Memos server (%1)."), tostring(err))
    end
    local old = plugin.store.memos or {}
    local same = old.server == server
    plugin.store.memos = { server = server, token = token, prefix = trial.store.prefix,
        user = user.displayName ~= "" and user.displayName or user.username, user_name = user.name,
        queue = same and old.queue or nil, sync_tags = same and old.sync_tags or nil }
    plugin:save()
    if old.server ~= server then os.remove(Memos.cachePath()); Notes.notes = nil end
    Memos.forgetLacks() -- (spaces, journaling mode: asked again, in case the server was updated)
    return true
end

--- Not connected yet: how to connect (in the Notes tab).
--- The ways to connect (ZenOS rows: short labels, the explanation behind About).
function Notes.connectItems(plugin)
    local Rows = require("gzreader_rows")
    if require("gzreader_net").usb then
        -- no Wi-Fi: the sync page connects to Memos (gzreader_usbsync.lua)
        return Rows.mark({
            { text = _("Sync with computer"), gz_icon = Rows.FILE.usb, callback = function() require("gzreader_usbsync").show(plugin) end },
            Rows.about(_("About notes"), _("Notes come from Memos through your computer: connect Memos on the sync page, then sync. Notes you write here go back with the next sync.")),
        })
    end
    return Rows.mark({
        { text = _("Connect with QR code"), gz_icon = "send", callback = function()
            require("gzreader_net").run(function() Notes.qrConnect(plugin) end, { reason = "connecting to Memos" })
        end },
        { text = _("Connect by typing"), gz_icon = "keyboard", callback = function() Notes.typeConnect(plugin) end },
        { text = _("Copy from another GZreader"), gz_icon = "copy", callback = function() Notes.copyConnect(plugin) end },
        Rows.about(_("About Memos"), _("Connect with QR code: a code to open on your phone, where you enter the address and token.\n\nYou need your Memos address and an access token: in Memos, open Settings → Access Tokens and create one.")),
    })
end

function Notes.showConnect(plugin, again)
    local items = Notes.connectItems(plugin)
    local menu
    menu = Menu:new{
        title = _("Notes: connect to Memos"), item_table = items, covers_fullscreen = true, is_borderless = true,
        is_popout = false, title_bar_fm_style = true,
        -- (over a book: full screen, no tab bar: gzreader_tabs.lua's Tabs.frame)
        name = require("gzreader_tabs").overBook() and require("gzreader_tabs").OVER_NAME or nil,
        _gz_navbar_tab_id = (not again and not require("gzreader_tabs").overBook()) and Notes.TAB_ID or nil,
        onMenuSelect = function(_m, item) if item.callback then item.callback() end return true end,
    }
    if not again then menu._gz_navbar_tab_id = Notes.TAB_ID end
    menu.key_events.LeftButtonTap = nil
    if not again then pcall(Notes.decorate, menu, _("Notes")) end
    require("gzreader_rows").apply(menu)
    Notes.connect_menu = menu
    UIManager:show(menu)
    return menu
end

local function connected(plugin)
    if Notes.connect_menu then closeTop(Notes.connect_menu); Notes.connect_menu = nil end
    if Notes.board then closeTop(Notes.board) end
    info(T(_("Connected to Memos as %1."), plugin.store.memos.user or "?"), 3)
    Notes.notes = nil
    Notes.show(plugin)
end

function Notes.typeConnect(plugin)
    local MultiInputDialog = require("ui/widget/multiinputdialog")
    local d
    d = MultiInputDialog:new{
        title = _("Connect to Memos"),
        fields = {
            { description = _("Memos address"), text = (plugin.store.memos or {}).server or "", hint = "https://memos.example.com" },
            { description = _("Access token"), text = "", hint = _("from Memos → Settings → Access Tokens"), text_type = "password" },
        },
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
            { text = _("Connect"), is_enter_default = true, callback = function()
                local f = d:getFields()
                UIManager:close(d)
                require("gzreader_net").run(function()
                    local ok, err = Notes.connect(plugin, f[1], f[2])
                    if ok then connected(plugin) else info(err) end
                end, { reason = "connecting to Memos" })
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
end

--- Copy Memos from another GZreader on the Wi-Fi (gzreader_copy.lua); back
--- in the Notes tab, connected, when it worked.
function Notes.copyConnect(plugin)
    require("gzreader_copy").receive(plugin, { only = "notes", on_done = function(res)
        if not (res.notes and Notes.client(plugin):isConnected()) then return end
        if not (Notes.connect_menu or Notes.board) then return end
        if Notes.connect_menu then closeTop(Notes.connect_menu); Notes.connect_menu = nil end
        if Notes.board then closeTop(Notes.board) end
        Notes.notes = nil
        Notes.show(plugin)
    end })
end

--- Connect with QR code: the phone page (gzreader_phone.lua), at Notes.
--- Back in the Notes tab afterwards when it was connected there.
function Notes.qrConnect(plugin)
    require("gzreader_phone").open(plugin, { section = "notes", on_close = function(changes)
        if not (changes.notes and Notes.client(plugin):isConnected()) then return end
        if not (Notes.connect_menu or Notes.board) then return end
        if Notes.connect_menu then closeTop(Notes.connect_menu); Notes.connect_menu = nil end
        if Notes.board then closeTop(Notes.board) end
        Notes.notes = nil
        Notes.show(plugin)
    end })
end

return Notes
