--[[--
The Notes tab's editor (new notes and edits): a full page, or for the quick
panel's Quick note a window over whatever is on the screen (`showFloating`;
a tap outside it closes it, as Back does). Memos notes are Markdown; a
toolbar adds it for you:

  • List   ☐ Check   1. Num   H Head   I   B   # Tag   |  Save

- Menu jumps to the toolbar from anywhere in the text, the cursor staying
  where it is (on the tool used last); Menu again (or ▲) goes back to the
  text. ▼ from the last line also reaches it. ◀ ▶ choose; Press applies to
  the line the cursor is on (lists, checklists, headings) or adds the markers
  at the cursor (italic, bold).
- Shortcuts from anywhere: Alt+L list, Alt+C checklist, Alt+N numbered,
  Alt+H heading, Alt+K italic, Alt+B bold, Alt+G tag, Alt+S save,
  Alt+V who can see it. (Alt + the top row types 1–0 on the Kindle Keyboard,
  so those letters aren't shortcuts here.)
- # Tag: your tags, or a new one (the keyboard has no # key; Sym+G also types #).
- + Block (Alt+F; "/" on an empty line, as in Memos; the selection bar's +
  and ⋮ on touch Kindles): what Memos' "/" menu adds (Heading 1–4, the
  lists, Quote, Callout, Collapsible section, Code block, Table, Divider;
  gzreader_blocks.lua's MENU).
- New notes are private unless you choose otherwise.
- Draw (touch Kindles): drawings to go with the note
  (`gzreader_drawscreen.lua`: pages, each on its paper), sent to Memos as
  drawings you can edit there. A note that has drawings opens them for
  editing right away (Edit edits the drawings; Done goes back to the text);
  Done over the old ones replaces them.
- Touch Kindles edit the note formatted, as in Memos' web editor
  (`gzreader_richedit.lua`): no Markdown markers or `&nbsp;` to see; hold
  and drag to select, and the toolbar formats the selection.
- Back: asks whether to save when something changed.
]]

local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local lfs = require("libs/libkoreader-lfs")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local util = require("util")
local Touch = require("gzreader_touch")
local Log = require("gzreader_log")
local T = require("ffi/util").template
local _ = require("gettext")

local Saving = require("gzreader_saving")
local Screen = Device.screen
local S = function(px) return Screen:scaleBySize(px) end

local NoteEditor = {}
NoteEditor.TAGS_WAIT = 15 -- (s) Memos' tag suggestions waited for, at most; then the note's saved as it is

NoteEditor.TOOLS = {
    { id = "list", label = "\u{2022} " .. _("List"), key = "L", prefix = "- ", help = _("bulleted list") },
    { id = "check", label = "\u{2610} " .. _("Check"), key = "C", prefix = "- [ ] ", help = _("checklist") },
    { id = "numbered", label = "1. " .. _("Num"), key = "N", prefix = "1. ", help = _("numbered list") },
    { id = "heading", label = "H " .. _("Head"), key = "H", prefix = "## ", help = _("heading") },
    { id = "italic", label = "I", key = "K", wrap = "*", help = _("italic") },
    { id = "bold", label = "B", key = "B", wrap = "**", help = _("bold") },
    { id = "tag", label = "# " .. _("Tag"), key = "G", help = _("add a tag") },
    { id = "block", label = "+ " .. _("Block"), key = "F", help = _("heading, quote, callout, code, table…") },
}

--- Memos' "/" menu (gzreader_blocks.lua's MENU), as the editor names it.
NoteEditor.BLOCK_LABELS = {
    h1 = "H1   " .. _("Heading 1"), h2 = "H2   " .. _("Heading 2"), h3 = "H3   " .. _("Heading 3"),
    h4 = "H4   " .. _("Heading 4"), bullet = "\u{2022}    " .. _("Bullet list"), ordered = "1.   " .. _("Numbered list"),
    task = "\u{2610}    " .. _("To-do list"), quote = "\u{275D}    " .. _("Quote"), callout = "\u{24D8}    " .. _("Callout"),
    details = "\u{25B8}    " .. _("Collapsible section"), code = "{ }  " .. _("Code block"), table = "\u{25A6}    " .. _("Table"),
    divider = "\u{2014}   " .. _("Divider"),
    flashcard = "\u{25AD}    " .. _("Flashcard"), question = "?    " .. _("Multiple-choice question"),
    deck = "\u{2630}    " .. _("Flashcard deck"),
}
NoteEditor.CALLOUT_LABELS = { NOTE = _("Note"), TIP = _("Tip"), IMPORTANT = _("Important"), WARNING = _("Warning"),
    CAUTION = _("Caution") }

-- Touch Kindles edit the note formatted (Memos' web editor); false: Markdown, as on keyboard Kindles.
NoteEditor.RICH = true

-- The toolbar on touch Kindles (the formatted page): on the selection, or the cursor's line or word.
-- (the Markdown row's tools on the formatted page of a keyboard Kindle: gzreader_richedit.lua's names)
NoteEditor.RICH_ID = { list = "bullet", check = "task", numbered = "ordered", heading = "heading", italic = "italic", bold = "bold" }
NoteEditor.RICH_TOOLS = {
    { id = "heading", label = "H " .. _("Head") },
    { id = "bullet", label = "\u{2022} " .. _("List") },
    { id = "task", label = "\u{2610} " .. _("Check") },
    { id = "ordered", label = "1. " .. _("Num") },
    { id = "bold", label = "B" },
    { id = "italic", label = "I" },
    { id = "tag", label = "# " .. _("Tag") },
}

NoteEditor.VISIBILITY = { "PRIVATE", "PROTECTED", "PUBLIC" }
-- In a space (Memos v0.31), also "only its members", second as in Memos' own menu.
NoteEditor.VISIBILITY_IN_SPACE = { "PRIVATE", "SPACE", "PROTECTED", "PUBLIC" }
--- Seconds the top row ignores taps after the drawing screen closes (Done is
--- in the same corner as Private ▾ and Save: a second tap on a slow Done
--- landed on them).
NoteEditor.TAP_GUARD_S = 0.8

--- True while taps on the top row are ignored: within TAP_GUARD_S of `since`
--- (seconds; nil: never).
function NoteEditor.guarded(since, now)
    return since ~= nil and now ~= nil and now >= since and now - since < NoteEditor.TAP_GUARD_S
end

NoteEditor.VIS_LABEL = { PRIVATE = _("Private"), PROTECTED = _("Signed-in users"), PUBLIC = _("Public"),
    SPACE = _("Space members") }

--- Who can see a note in `space` (nil: none): the choices Alt+V goes through.
--- (Space members only in a space, or for a note that already has it.)
function NoteEditor.visibilities(space, current)
    if space or current == "SPACE" then return NoteEditor.VISIBILITY_IN_SPACE end
    return NoteEditor.VISIBILITY
end

--- The next visibility after `current` (Alt+V, a tap).
function NoteEditor.nextVisibility(current, space)
    local list = NoteEditor.visibilities(space, current)
    local i = 1
    for j, v in ipairs(list) do if v == current then i = j end end
    return list[i % #list + 1]
end

--- Moving a note out of its space: "Space members" can't stay (Memos
--- refuses it without a space), so it becomes Private, as in Memos' own
--- Move dialog. Otherwise who can see it stays as it was.
function NoteEditor.visibilityAfterMove(visibility, space)
    if not space and visibility == "SPACE" then return "PRIVATE" end
    return visibility
end

---------------------------------------------------------------- Markdown edits (plain text, tested)

-- Line prefixes the list tools replace one another with.
local PREFIXES = { "^%- %[[ xX]%] ", "^[%-%*%+] ", "^%d+[%.%)] ", "^#+ " }

local function lineBounds(chars, pos)
    local s = pos
    while s > 1 and chars[s - 1] ~= "\n" do s = s - 1 end
    local e = pos
    while e <= #chars and chars[e] ~= "\n" do e = e + 1 end
    return s, e - 1
end

--- Apply a line tool to the line holding the cursor. `text`, `pos` (the
--- cursor, 1-based character position): returns the new text and cursor.
function NoteEditor.applyPrefix(text, pos, tool)
    local chars = util.splitToChars(text)
    pos = math.max(1, math.min(pos, #chars + 1))
    local s, e = lineBounds(chars, pos)
    local line = table.concat(chars, "", s, e)
    local indent, body = line:match("^(%s*)(.*)$")
    local old = ""
    for _i, pat in ipairs(PREFIXES) do
        local m = body:match(pat)
        if m then old = m; break end
    end
    local prefix = tool.prefix
    if tool.id == "numbered" then
        -- continue the list above
        local ps = s - 1
        if ps >= 1 then
            local pls = lineBounds(chars, ps)
            local prev = table.concat(chars, "", pls, ps - 1)
            local n = prev:match("^%s*(%d+)[%.%)] ")
            if n then prefix = (tonumber(n) + 1) .. ". " end
        end
    end
    local same = old ~= "" and (old == tool.prefix or (tool.id == "numbered" and old:match("^%d+[%.%)] ")))
    local new_body = body:sub(#old + 1)
    if not same then new_body = prefix .. new_body end
    local new_line = indent .. new_body
    local before = table.concat(chars, "", 1, s - 1)
    local after = table.concat(chars, "", e + 1)
    local shift = util.splitToChars(new_line)
    local delta = #shift - (e - s + 1)
    local cursor = math.max(s, pos + delta)
    if pos <= s + #util.splitToChars(indent .. old) then cursor = s + #shift end -- at the start: go after the marker
    if cursor > s + #shift then cursor = s + #shift end
    return before .. new_line .. after, cursor
end

--- Italic / bold markers at the cursor (the cursor goes between them). On a
--- word, the word is wrapped instead.
function NoteEditor.applyWrap(text, pos, mark)
    local chars = util.splitToChars(text)
    pos = math.max(1, math.min(pos, #chars + 1))
    local function word(c) return c and not c:match("^[%s%p]$") end
    local ws, we = pos, pos - 1
    while ws > 1 and word(chars[ws - 1]) do ws = ws - 1 end
    while we < #chars and word(chars[we + 1]) do we = we + 1 end
    local n = #util.splitToChars(mark)
    if we >= ws then -- inside or at the edge of a word: wrap it
        local before = table.concat(chars, "", 1, ws - 1)
        local w = table.concat(chars, "", ws, we)
        local after = table.concat(chars, "", we + 1)
        return before .. mark .. w .. mark .. after, we + 1 + 2 * n
    end
    local before = table.concat(chars, "", 1, pos - 1)
    local after = table.concat(chars, "", pos)
    return before .. mark .. mark .. after, pos + n
end

--- "#tag " at the cursor, with a space before it when needed.
function NoteEditor.insertTag(text, pos, tag)
    local chars = util.splitToChars(text)
    pos = math.max(1, math.min(pos, #chars + 1))
    local prev = chars[pos - 1]
    local ins = ((prev and not prev:match("%s")) and " " or "") .. "#" .. tag .. " "
    local before = table.concat(chars, "", 1, pos - 1)
    local after = table.concat(chars, "", pos)
    return before .. ins .. after, pos + #util.splitToChars(ins)
end

--- A tag as Memos reads it (letters, digits, - _ /).
function NoteEditor.cleanTag(s)
    s = (s or ""):gsub("^%s*#*", ""):gsub("%s+$", ""):gsub("%s+", "-")
    s = s:gsub("[^%w%-_/\128-\255]", ""):gsub("%-+$", "")
    return s
end

---------------------------------------------------------------- the window (a quick note)

--- The quick note's window: as wide as fits (a margin each side, no wider
--- than a Kindle 3's page), its text box about a quarter of the screen,
--- centred in what the on-screen keyboard leaves (`kb_h`, 0 without one).
--- `chrome_h`: the window's height without the text; `s`: Screen:scaleBySize.
--- Returns { x, y, w, h, text_h } (pure: run_tests.lua).
function NoteEditor.floatingBox(sw, sh, kb_h, chrome_h, s)
    local gap = s(16)
    local w = math.min(sw - 2 * gap, s(560))
    local free = sh - (kb_h or 0)
    local text_h = math.min(math.floor(sh * 0.28), free - chrome_h - 2 * gap)
    text_h = math.max(text_h, s(60))
    local h = chrome_h + text_h
    local y = math.max(math.min(gap, math.floor(free / 2)), math.floor((free - h) / 2))
    return { x = math.floor((sw - w) / 2), y = y, w = w, h = h, text_h = text_h }
end

--- The quick note's drawing: a square sticky note in the middle of the screen,
--- as large as fits (a margin around it, no larger than STICKY_MAX). Pure.
NoteEditor.STICKY_MAX = 620
function NoteEditor.stickyRect(sw, sh, s)
    local side = math.min(sw - 2 * s(18), sh - 2 * s(48), s(NoteEditor.STICKY_MAX))
    return { x = math.floor((sw - side) / 2), y = math.floor((sh - side) / 2), w = side, h = side }
end

--- The quick note's look: a sticky note (the board's): pale paper, a strip of tape
--- at the top, a shadow under it, square corners.
NoteEditor.STICKY_PAPER = 0.07
NoteEditor.STICKY_SHADOW = 0.30
NoteEditor.STICKY_TAPE = 0.22

---------------------------------------------------------------- the page

local Editor = InputContainer:extend{ covers_fullscreen = true, _gz_private_note = true,
    gz_no_flash = true } -- (typing: no flash at every key on a Kindle 3, gzreader_eink)

-- The text box: Alt shortcuts reach the editor before the box types them,
-- and Alt + the top row types 1–0 (the Kindle Keyboard's numbers).
local ALT_DIGITS = { Q = "1", W = "2", E = "3", R = "4", T = "5", Y = "6", U = "7", I = "8", O = "9", P = "0" }

--- Memos' "/" menu entry `id` (gzreader_blocks.lua's MENU; `callout`: its
--- kind) in Markdown `text` at cursor `pos`: a heading or list turns the
--- cursor's line into it; the others fill an empty line, or go after the
--- cursor's line with a blank line between. `slash`: a "/" just typed
--- before the cursor is taken out first. Returns the new text and cursor.
function NoteEditor.insertBlock(text, pos, id, callout, slash)
    local Blocks = require("gzreader_blocks")
    local m = Blocks.menuItem(id)
    local chars = util.splitToChars(text)
    pos = math.max(1, math.min(pos, #chars + 1))
    if slash and chars[pos - 1] == "/" then
        table.remove(chars, pos - 1)
        pos = pos - 1
        text = table.concat(chars)
    end
    local md, at = Blocks.menuMarkdown(id, callout)
    if not md then return text, pos end
    if m.kind then return NoteEditor.applyPrefix(text, pos, { id = m.kind == "ordered" and "numbered" or id, prefix = md }) end
    local s, e = lineBounds(chars, pos)
    local before, after = table.concat(chars, "", 1, s - 1), table.concat(chars, "", e + 1)
    if table.concat(chars, "", s, e):match("^%s*$") then
        return before .. md .. after, s + at - 1
    end
    -- (after the line: a blank line before it, and after it when more follows)
    local lead = "\n\n"
    local tail = after ~= "" and (after:match("^\n\n") and "" or "\n") or ""
    local line = table.concat(chars, "", s, e)
    return before .. line .. lead .. md .. tail .. after, s + #util.splitToChars(line) + 2 + at - 1
end

local function makeInput(editor, opts)
    local InputText = require("ui/widget/inputtext")
    local Box = InputText:extend{}
    -- "/" typed on an empty line: Memos' block menu (the "/" goes when one is chosen)
    function Box:addChars(chars)
        InputText.addChars(self, chars)
        if chars == "/" and editor.blockMenu then
            local c, p = self.charlist or {}, self.charpos or 1
            if c[p - 1] == "/" and (p - 2 < 1 or c[p - 2] == "\n") and (c[p] == nil or c[p] == "\n") then
                UIManager:nextTick(function() editor:blockMenu{ slash = true } end)
            end
        end
    end
    function Box:onKeyPress(key)
        if not self.focused then return false end
        if key.modifiers and key.modifiers.Alt and not key.modifiers.Shift then
            if editor:onShortcut(key.key) then return true end
            local d = ALT_DIGITS[key.key] or (tostring(key.key):match("^%d$") and key.key)
            if d then self:addChars(d); return true end
        end
        if key.key and tostring(key.key):match("^%d$") and not (key.modifiers and key.modifiers.Alt) then
            self:addChars(key.key)
            return true
        end
        return InputText.onKeyPress(self, key)
    end
    return Box:new(opts)
end

function Editor:init()
    -- (the note's draft, kept while writing: gzreader_saving.lua)
    self.draft_key = Saving.keyOf(self.memo)
    -- (beside a book, gzreader_notespane.lua: the page is the notes' part of the screen)
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    if not self.floating then sw, sh = require("gzreader_notespane").size() end
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    self.visibility = (self.memo and self.memo.visibility) or "PRIVATE"
    self.original = self.memo and self.memo.content or ""
    self.original_vis = self.visibility
    -- its space (Memos v0.31): a chip beside who can see it, when you have spaces
    if self.memo then self.space = self.memo.space end -- (a new note: the space it was given, if any)
    self.original_space = self.space
    self.has_spaces = (self.spaces and #self.spaces > 0) or self.space ~= nil
    -- the note's drawings once the drawing screen has been opened: every page,
    -- { att (in Memos), path, filename, changed, removed } (nil: as in Memos)
    self.pages = nil
    self.focus_tool = nil
    self.key_events = {
        ToolLeft = { { "Left" } },
        ToolRight = { { "Right" } },
        ToolUp = { { "Up" } },
        ToolDown = { { "Down" } },
        ToolPress = { { "Press" } },
        ToolbarToggle = { { "Menu" } },
        CloseDialog = { { Device.input and Device.input.group and Device.input.group.Back or "Back" } },
    }
    local margin = self.floating and S(10) or S(12)
    self.margin = margin
    -- a quick note: a window (the screen less a margin each side); otherwise the page
    self.win_w = self.floating and NoteEditor.floatingBox(sw, sh, 0, 0, S).w - 2 * Size.border.window or sw
    self.inner = self.win_w - 2 * margin
    self.title_h, self.tool_h, self.footer_h = S(44), S(40), S(30)
    local text_h = sh - self.title_h - self.tool_h - self.footer_h - S(28)
    self.touch = Touch.on() and not Touch.keys()
    -- Kindle 4: the on-screen keyboard too (the 5-way types on it); Menu goes
    -- to the toolbar (the keyboard hides) and back
    self.dpad = Touch.dpad()
    self.vk = self.touch or self.dpad
    -- (taps and keys reach the editor under the on-screen keyboard, as in KOReader's input dialogs)
    if self.vk then self.is_always_active = true end
    -- touch: the note formatted, typed into as in Memos' web editor
    -- (`gzreader_richedit.lua`; Markdown when it can't be read that way).
    -- (Not in a window over the screen: a quick note keeps its text box.)
    -- (a keyboard Kindle too: the same page, typed on with its keys; the Kindle 4, whose 5-way
    -- types on the on-screen keyboard, and a quick note's window keep the Markdown text box)
    local keys_page = not self.touch and not self.dpad and not self.floating
    if (self.touch or keys_page) and NoteEditor.RICH and not self.floating then
        -- (laid out again after a rotation: the page as it is now, gzRelayout)
        local ok, doc = true, self._gz_doc
        if not doc then ok, doc = pcall(require("gzreader_blocks").parse, self.original) end
        if ok then
            self.rich = true
            self.doc = doc
        else
            Log.warn("notes: not read as blocks, editing Markdown:", tostring(doc))
        end
    end
    -- touch, the full page: Save at the top right (beside Space and Private, where the drawing screen's Done is)
    self.save_top = self.touch and not self.floating or nil
    -- (and its top row is the drawing screen's bar: ←, the note's name, ✎ # ⋮ Done; Editor:notebookBar)
    -- a keyboard Kindle, the full page: the same bar (the note's name; who can see it, its space and
    -- its tags under it), without buttons: Alt+M has the rest (who can see it, space, Archive, Delete)
    self.keys_bar = not self.touch and not self.dpad and not self.floating or nil
    if self.save_top or self.keys_bar then self.title_h = S(52) end
    if self.rich and self.touch then self.tool_h = S(50) end -- (the row under the title: the note's sheets)
    local function box(h)
        -- (the formatted page: made once, its own height above its keyboard)
        if self.rich then
            if not self.rich_input and self.pictures and not self.picture_source then
                self.picture_source = self.pictures(function()
                    if not self.closed and self.rich_input then self.rich_input:relayoutPictures() end
                end)
            end
            self.rich_input = self.rich_input or require("gzreader_richedit"):new{
                width = self.inner, max_height = self.keys_bar and h or (sh - self.title_h - self.tool_h - S(16)),
                keys = self.keys_bar,
                doc = self.doc, editor = self, at_start = self.memo == nil,
                hint = _("Write a note. #words become tags."),
                pictures = self.picture_source,
            }
            return self.rich_input
        end
        return makeInput(self, {
            text = self.original, width = self.inner - 2 * (S(8) + Size.border.thin), height = h, scroll = true,
            face = Font:getFace("cfont", 20), parent = self, focused = true,
            padding = S(8), margin = 0, bordersize = Size.border.thin,
            hint = _("Write a note. #words become tags."),
            gz_multiline = true, -- (the on-screen keyboard keeps Enter and ← →)
            gz_hash_key = true, -- (and has a # key: gzreader_hashkey.lua)
        })
    end
    if self.floating and not self.vk then
        self.box = NoteEditor.floatingBox(sw, sh, 0, self:floatingChrome(), S)
        text_h = self.box.text_h
    end
    self.input = box(text_h)
    if self.vk then
        -- touch: the toolbar under the title, the text box above the on-screen keyboard
        self.footer_h = self.dpad and S(26) or 0
        local kb = self.input.keyboard
        local kb_h = kb and kb.dimen and kb.dimen.h or math.floor(sh * 0.4)
        if self.input.free then pcall(self.input.free, self.input) end
        text_h = sh - self.title_h - self.tool_h - kb_h - S(24) - (self.dpad and S(26) or 0)
        if self.floating then
            self.box = NoteEditor.floatingBox(sw, sh, kb_h, self:floatingChrome(), S)
            text_h = self.box.text_h
        end
        self.input = box(text_h)
    end
    self.title_slot = VerticalGroup:new{}
    self.bar_slot = VerticalGroup:new{}
    self.hint_slot = VerticalGroup:new{}
    local column
    if self.vk then
        column = VerticalGroup:new{ align = "center",
            self.title_slot,
            self.bar_slot,
            self.hint_slot, -- (Kindle 4: what the keys do)
            VerticalSpan:new{ width = S(8) },
            self.input,
            self.floating and VerticalSpan:new{ width = S(8) } or nil,
        }
    else
        column = VerticalGroup:new{ align = "center",
            self.title_slot,
            self.input,
            VerticalSpan:new{ width = S(10) },
            self.bar_slot, -- at the bottom: ▼ from the last line reaches it, ▲ goes back
            VerticalSpan:new{ width = S(8) },
            self.hint_slot,
            self.floating and VerticalSpan:new{ width = S(6) } or nil,
        }
        -- (the formatted page has no frame of its own: a little room under the bar's line)
        if self.keys_bar and self.rich then table.insert(column, 2, VerticalSpan:new{ width = S(8) }) end
    end
    if self.floating then
        -- a window: what's under it (the book, Home) stays on the screen around it
        -- (a sticky note: pale paper, square corners; the tape and the shadow in paintTo)
        self.frame = FrameContainer:new{ padding = 0, bordersize = Size.border.window, radius = 0,
            background = Blitbuffer.gray(NoteEditor.STICKY_PAPER), column }
        self[1] = VerticalGroup:new{ align = "left", VerticalSpan:new{ width = self.box.y },
            HorizontalGroup:new{ HorizontalSpan:new{ width = self.box.x }, self.frame } }
        if Touch.on() then
            self.ges_events = { TapOutside = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
    else
        self[1] = FrameContainer:new{
            width = sw, height = sh, padding = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE,
            column,
        }
    end
    -- touch: a swipe down from the top opens the quick panel, as at Home and in a book
    if Touch.on() and self.plugin then
        self.ges_events = self.ges_events or {}
        self.ges_events.PullPanel = { GestureRange:new{ ges = "swipe", range = function() return self:pullZone() end } }
    end
    self:drawChrome()
    if self.keys_bar then
        -- (the text box is a whole number of lines tall: if the page is taller than the screen
        -- with its bar, toolbar and the keys at the foot, the box gives way)
        local over = column:getSize().h - sh
        if over > 0 then self:shorten(column, box, text_h, over) end
    end
end

--- The page `over` pixels too tall for the screen: its text box made shorter.
function Editor:shorten(column, box, text_h, over)
    if self.rich then
        -- (the formatted page: any height)
        local page = self.input
        page.height = math.max(S(80), page.height - over)
        page.dimen.h = page.height
        page:keepCursorInView()
        column:resetLayout()
        return
    end
    if self.input.free then pcall(self.input.free, self.input) end
    self.input = box(text_h - over)
    column[2] = self.input
    column:resetLayout()
end

--- Where a swipe down opens the quick panel: the title row (and a little
--- under it) of the page; above a quick note's window, the top of the screen.
function Editor:pullZone()
    local sw = Screen:getWidth()
    if self.floating and self.box then
        return Geom:new{ x = 0, y = 0, w = sw, h = math.max(S(60), self.box.y) }
    end
    return Geom:new{ x = 0, y = 0, w = sw, h = self.title_h + S(16) }
end

--- A swipe down from the top: the quick panel over the note, as at Home and
--- in a book. The note stays as written under it; the on-screen keyboard
--- steps aside while the panel is open and comes back after.
function Editor:onPullPanel(_arg, ges)
    if not (ges and ges.direction == "south") then return false end
    local Panel = require("gzreader_panel")
    Log.info("notes: the quick panel pulled down over the editor")
    Panel.show(self.plugin)
    if Panel.open then self:keyboardAside(Panel.open) end
    return true
end

--- A quick note's window without its text box: title, toolbar, key hints,
--- the spaces between, the text box's own frame and the window's border.
function Editor:floatingChrome()
    local around_text = 2 * (S(8) + Size.border.thin) + 2 * Size.border.window
    if self.vk then return self.title_h + self.tool_h + self.footer_h + S(8) + S(8) + around_text end
    return self.title_h + S(10) + self.tool_h + S(8) + self.footer_h + S(6) + around_text
end

--- A tap outside the quick note's window: as Back (asks to save when
--- something was written).
function Editor:onTapOutside(_arg, ges)
    local d = self.frame and self.frame.dimen
    if not (d and ges and ges.pos) or ges.pos:intersectWith(d) then return false end
    return self:onCloseDialog()
end

--- What a redraw refreshes: the window, or the page.
function Editor:area()
    if self.frame and self.frame.dimen then
        if not self.floating then return self.frame.dimen end
        -- (the sticky note's shadow, and its tape above the top edge)
        local d = self.frame.dimen
        return Geom:new{ x = d.x, y = d.y - S(10), w = d.w + S(8), h = d.h + S(18) }
    end
    return self.dimen
end

--- Touch and the Kindle 4: KOReader keeps the on-screen keyboard above every
--- other window, so it hid the lower half of `dialog` (Save this note?, Add a
--- tag, New tag). It steps aside while the dialog is open and comes back
--- once it's closed, if the note is still the window in front.
function Editor:keyboardAside(dialog)
    if not (self.vk and self.input and self.input.onCloseKeyboard) then return end
    self.input:onCloseKeyboard()
    local closed = dialog.onCloseWidget
    dialog.onCloseWidget = function(d, ...)
        local r
        if closed then r = closed(d, ...) end
        UIManager:nextTick(function() self:keyboardBack() end)
        return r
    end
end

--- The keyboard again, when the editor is in front (only the keyboard or a
--- message above it) and not on the Kindle 4's toolbar.
function Editor:keyboardBack()
    if not (self.vk and self.input and self.input.onShowKeyboard) or (self.dpad and self.focus_tool) then return end
    local st = UIManager._window_stack or {}
    for i = #st, 1, -1 do
        local w = st[i].widget
        if w == self then self.input:onShowKeyboard(); return true end
        if w.name ~= "VirtualKeyboard" and not w.toast then return end
    end
end

--- Touch: `widget`, tapped, runs `fn`.
local function tapTarget(widget, fn)
    if not Touch.on() then return widget end
    local size = widget:getSize()
    local box = InputContainer:new{ dimen = Geom:new{ w = size.w, h = size.h }, widget }
    box.ges_events = { TapIt = { GestureRange:new{ ges = "tap", range = function() return box.dimen end } } }
    function box:onTapIt() fn(); return true end
    return box
end

--- Seconds now (monotonic).
function Editor.now()
    local time = require("ui/time")
    return time.to_s(time.now())
end

--- A tap target in the top row: ignored just after the drawing screen closed
--- (NoteEditor.TAP_GUARD_S), so a second tap on its Done does nothing here.
function Editor:topTap(widget, fn)
    return tapTarget(widget, function()
        if NoteEditor.guarded(self.drawing_closed_at, Editor.now()) then
            Log.info("notes: a tap on the editor's top row right after the drawing closed: ignored")
            self.taps_ignored = (self.taps_ignored or 0) + 1
            return
        end
        fn()
    end)
end

function Editor:onCloseWidget()
    -- (a voice note still recording for this note, which wasn't saved: dropped; saved: it was stopped and kept in save)
    local Voice = package.loaded["gzreader_voicenote"]
    if Voice then pcall(Voice.noteLeaving, self, false) end
    self.closed = true
    if self.picture_source and self.picture_source.free then self.picture_source.free() end
    if self.input and self.input.onCloseKeyboard then pcall(self.input.onCloseKeyboard, self.input) end
end

--- The on-screen keyboard back a moment later, if the note is still open
--- then: closed meanwhile (a tap outside the quick note while the Kindle
--- was still redrawing after the drawing screen), the keyboard stayed over
--- the book with nothing under it (the owner, 2026-11-16).
function Editor:keyboardSoon()
    if not self.vk then return end
    UIManager:nextTick(function()
        if self.closed or not self.input or not self.input.onShowKeyboard then return end
        -- (nor while its drawing is open over it: the keyboard, which KOReader keeps above every window, covered
        -- the sticky note of a quick note opened to draw on, and nothing on the screen answered; the owner, 2026-12-01)
        if self.drawing_rect then return end
        for _i, w in ipairs(UIManager._window_stack or {}) do
            if w.widget == self then return self.input:onShowKeyboard() end
        end
    end)
end

function Editor:onShow()
    local offered
    if not self.draft_started and not self.popup_only then
        self.draft_started = true
        if not self.drawing_first then offered = self:offerDraft() end -- (not over a drawing opened first)
        self:keepDrafts()
    end
    -- touch: the on-screen keyboard, at once (not when the drawing screen opens over it first, as a
    -- quick note's sticky note does on a pen Kindle, nor under a draft's question: it comes when that's answered)
    self.draft_offered = offered and true or nil
    if not self.drawing_first and not self.draw_first and not offered then self:keyboardSoon() end
end

--- What was being written here before (a crash, a restart, the battery): offered back.
function Editor:offerDraft()
    local draft = Saving.readDraft(self.draft_key)
    if not Saving.differs(draft, self.original, self.original_vis, self.original_space) then
        if draft then Saving.dropDraft(self.draft_key) end
        return
    end
    Log.info("notes: an unsaved draft offered back") -- (never its words)
    local dialog
    local function back() UIManager:close(dialog); self:keyboardSoon() end
    dialog = ButtonDialog:new{ title = _("This note has changes that weren't saved. Put them back?"), buttons = {
        { { text = _("Put them back"), align = "left", callback = function()
            back()
            self.input:setText(draft.text)
            if draft.space ~= nil then self.space = draft.space or nil end
            if draft.visibility and NoteEditor.VIS_LABEL[draft.visibility] then self.visibility = NoteEditor.visibilityAfterMove(draft.visibility, self.space) end
            self:drawChrome()
            UIManager:setDirty(self, "ui")
        end } },
        { { text = _("Start from the saved note"), align = "left", callback = function()
            back()
            Saving.dropDraft(self.draft_key)
        end } },
    } }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    self.draft_dialog = dialog
    UIManager:show(dialog)
    return dialog
end

--- Every few seconds while the note is open: what's written kept on the Kindle (a draft)
--- when it changed, so it's never lost before it's saved.
function Editor:keepDrafts()
    local function look()
        if self.closed or self.saved then return end
        local ok, text = pcall(Saving.draftText, self)
        if ok then Saving.keep(self, text) end
        UIManager:scheduleIn(Saving.DRAFT_EVERY, look)
    end
    self.draft_text, self.draft_vis, self.draft_space = self.original, self.original_vis, self.original_space
    UIManager:scheduleIn(Saving.DRAFT_EVERY, look)
end

--- The window's title: a quick note's in the board's handwriting ("Quick note").
function Editor:windowTitle()
    if self.floating then
        local ok, face = pcall(require("gzreader_sticky").hand, 24)
        return TextWidget:new{ text = self.memo and _("Edit note") or _("Quick note"),
            face = ok and face or Font:getFace("smalltfont", 21), bold = not ok }
    end
    return TextWidget:new{ text = self.memo and _("Edit note") or _("New note"), face = Font:getFace("smalltfont", 21), bold = true }
end

--- The quick note's pencil: a sticky note of its own to draw on (a black dot in its
--- corner when there's a drawing).
function Editor:pencilButton()
    local IconWidget = require("ui/widget/iconwidget")
    local isz, pad = S(26), S(7)
    local side = isz + 2 * pad
    local group = OverlapGroup:new{ dimen = Geom:new{ w = side, h = side },
        CenterContainer:new{ dimen = Geom:new{ w = side, h = side },
            IconWidget:new{ file = require("gzreader_notebar").ICON_DIR .. "pencil.svg", width = isz, height = isz, alpha = true } } }
    if self:hasDrawing() then
        local dot = S(10)
        group[#group + 1] = RightContainer:new{ dimen = Geom:new{ w = side - S(5), h = dot + S(5) },
            VerticalGroup:new{ VerticalSpan:new{ width = S(5) },
                FrameContainer:new{ width = dot, height = dot, padding = 0, margin = 0, bordersize = 0, radius = math.floor(dot / 2),
                    background = Blitbuffer.COLOR_BLACK, VerticalSpan:new{ width = 0 } } } }
    end
    return FrameContainer:new{ padding = 0, radius = S(6), bordersize = Size.border.thick,
        background = Blitbuffer.COLOR_WHITE, group }
end

function Editor:pencilTap()
    self.pencil_tap = self:topTap(self:pencilButton(), function() self:openDrawing() end)
    return self.pencil_tap
end

function Editor:drawChrome()
    local sw = self.win_w
    local margin = self.margin
    self.title_slot:clear()
    self.title_slot[1] = (self.save_top or self.keys_bar) and self:notebookBar(sw) or OverlapGroup:new{
        dimen = Geom:new{ w = sw, h = self.title_h },
        LeftContainer:new{ dimen = Geom:new{ w = sw, h = self.title_h },
            HorizontalGroup:new{ HorizontalSpan:new{ width = margin },
                self.touch and tapTarget(FrameContainer:new{ padding = S(6), bordersize = 0,
                    TextWidget:new{ text = "\u{2715}", face = Font:getFace("cfont", 22) } }, function() self:onCloseDialog() end)
                    or HorizontalSpan:new{ width = 0 },
                self.touch and HorizontalSpan:new{ width = S(8) } or HorizontalSpan:new{ width = 0 },
                self:windowTitle() } },
        RightContainer:new{ dimen = Geom:new{ w = sw, h = self.title_h },
            HorizontalGroup:new{
                (self.floating and self:canDraw()) and self:pencilTap()
                    or (self:canDraw() and not self.rich) and self:topTap(FrameContainer:new{ padding = S(6), radius = S(6), bordersize = Size.border.thick,
                    background = self:hasDrawing() and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
                    TextWidget:new{ text = self:drawingLabel(),
                        face = Font:getFace("cfont", 15), bold = true,
                        fgcolor = self:hasDrawing() and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK } },
                    function() self:openDrawing() end)
                    or HorizontalSpan:new{ width = 0 },
                HorizontalSpan:new{ width = (self:canDraw() and not self.rich) and S(8) or 0 },
                self.has_spaces and self:topTap(FrameContainer:new{ padding = S(6), radius = S(6),
                    bordersize = (self.touch or (self.dpad and self.focus_tool == #NoteEditor.TOOLS + 3)) and Size.border.thick
                        or (self.dpad and Size.border.thin) or 0,
                    TextWidget:new{ text = self:spaceLabel() .. ((self.touch or self.dpad) and "  \u{25BE}" or "  (Alt+A)"),
                        face = Font:getFace("cfont", 15), max_width = math.floor(sw * (self.save_top and 0.22 or 0.3)) } },
                        function() self:onShortcut("A") end)
                    or HorizontalSpan:new{ width = 0 },
                HorizontalSpan:new{ width = self.has_spaces and S(8) or 0 },
                self:topTap(FrameContainer:new{ padding = S(6), radius = S(6),
                    bordersize = (self.touch or (self.dpad and self.focus_tool == #NoteEditor.TOOLS + 2)) and Size.border.thick
                        or (self.dpad and Size.border.thin) or 0,
                    TextWidget:new{ text = NoteEditor.VIS_LABEL[self.visibility] .. ((self.touch or self.dpad) and "  \u{25BE}" or "  (Alt+V)"),
                        face = Font:getFace("cfont", 15) } }, function() self:onShortcut("V") end),
                -- touch: Save at the top right, where the drawing screen's Done is
                self.save_top and HorizontalSpan:new{ width = S(10) } or HorizontalSpan:new{ width = 0 },
                self.save_top and self:topTap(FrameContainer:new{ padding = S(6), padding_left = S(14), padding_right = S(14),
                    radius = S(6), bordersize = Size.border.thick, background = Blitbuffer.COLOR_BLACK,
                    TextWidget:new{ text = _("Save"), face = Font:getFace("cfont", 16), bold = true, fgcolor = Blitbuffer.COLOR_WHITE } },
                    function() self:save() end)
                    or HorizontalSpan:new{ width = 0 },
                HorizontalSpan:new{ width = margin } } },
    }
    local bar = HorizontalGroup:new{ align = "center" }
    -- (Save at the top on touch: this row is all the tools', or the sheets')
    local save_w = self.save_top and 0 or S(70)
    local save_gap = self.save_top and 0 or S(10)
    local tools = self:tools()
    local tool_w = math.floor((self.inner - save_w - save_gap) / math.max(1, #tools))
    if self.rich and self.touch then
        -- the formatted page: formatting comes up at the selection (gzreader_richedit.lua's bar);
        -- this row is the note's sheets (its drawings), and Save (at the top on touch)
        local strip = self:sheetStrip(self.inner - save_w - save_gap)
        bar[#bar + 1] = LeftContainer:new{ dimen = Geom:new{ w = self.inner - save_w - save_gap, h = self.tool_h }, strip }
    end
    for i, t in ipairs(tools) do
        local focused = self.focus_tool == i
        local fg = focused and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK
        local txt
        if t.id == "italic" then
            local ok, face = pcall(Font.getFace, Font, "./fonts/noto/NotoSerif-Italic.ttf", 19)
            txt = TextWidget:new{ text = "I", face = ok and face or Font:getFace("infofont", 17), fgcolor = fg }
        else
            txt = TextWidget:new{ text = t.label, face = Font:getFace("cfont", 15), bold = t.id == "bold" or focused, fgcolor = fg,
                max_width = tool_w - S(4) }
        end
        bar[#bar + 1] = tapTarget(FrameContainer:new{
            width = tool_w, height = self.tool_h, padding = 0, margin = 0, bordersize = Size.border.thin,
            background = focused and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
            CenterContainer:new{ dimen = Geom:new{ w = tool_w - 2, h = self.tool_h - 2 }, txt },
        }, function() self:useTool(i) end)
    end
    local save_focused = self.focus_tool == #tools + 1
    if not self.save_top then
        bar[#bar + 1] = HorizontalSpan:new{ width = S(10) }
        bar[#bar + 1] = tapTarget(FrameContainer:new{
            width = save_w, height = self.tool_h, padding = 0, bordersize = Size.border.thick, radius = S(6),
            background = save_focused and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
            CenterContainer:new{ dimen = Geom:new{ w = save_w - 4, h = self.tool_h - 4 },
                TextWidget:new{ text = _("Save"), face = Font:getFace("cfont", 18), bold = true,
                    fgcolor = save_focused and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK } },
        }, function() self:save() end)
    end
    self.bar_slot:clear()
    self.bar_slot[1] = bar
    if self.touch then return end -- (no key hints)
    local t = self.focus_tool and tools[self.focus_tool]
    local hint
    if self.dpad then
        hint = self.focus_tool and (_("\u{25C0} \u{25B6} choose   Press apply   Menu: back to the text"))
            or (self.has_spaces and _("Menu: toolbar, visibility, space, save     Back: close")
                or _("Menu: toolbar, visibility, save     Back: close"))
    elseif t then
        hint = t.help .. "  (Alt+" .. t.key .. ")   \u{00B7}   \u{25C0} \u{25B6} " .. _("choose") .. "   " .. _("Press apply")
            .. "   Menu " .. _("text")
    elseif self.focus_tool then
        hint = _("Save to Memos") .. "  (Alt+S)   \u{00B7}   Menu " .. _("back to the text")
    else
        hint = "Menu " .. _("toolbar") .. "   \u{00B7}   Alt+G " .. _("tag") .. "   Alt+C " .. _("check") .. "   Alt+B "
            .. _("bold") .. "   Alt+S " .. _("save") .. (self.keys_bar and ("   Alt+M " .. _("more")) or "")
    end
    self.hint_slot:clear()
    self.hint_slot[1] = CenterContainer:new{ dimen = Geom:new{ w = sw, h = self.footer_h },
        TextWidget:new{ text = hint, face = Font:getFace("cfont", 13), fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = self.inner } }
end

--- The touch editor's top bar, as the drawing screen's (gzreader_drawscreen.lua):
---   ✕  The note's name           ✎  🖼  #  🗂  🔒  ⋮  [Done]
---      Private · its space · #tags
--- ← leaves (asks to save when something changed); ✎ draws (its sheets);
--- the picture adds photos from Immich (when it's reachable); # adds a tag;
--- ⋮ has who can see it, its space, Draw and Close; Done saves. (Draw and
--- Photos are here, not in the row under it, as on the drawing screen and
--- an opened note.)
function Editor:notebookBar(sw)
    local hint = { NoteEditor.VIS_LABEL[self.visibility] or "" }
    if self.has_spaces then hint[#hint + 1] = self:spaceLabel() end
    local tags = {}
    for tag in (" " .. self:text()):gmatch("%s#([^%s#]+)") do
        if #tags < 4 then tags[#tags + 1] = "#" .. tag end
    end
    if #tags > 0 then hint[#hint + 1] = table.concat(tags, " ") end
    self.bar_title = self:heading() or (self.memo and _("Edit note") or _("New note"))
    if self.keys_bar then
        self.bar_buttons = {}
        return (require("gzreader_notebar").build{ width = sw, height = self.title_h, title = self.bar_title,
            hint = table.concat(hint, " \u{00B7} "), note = _("Alt+M more") })
    end
    local NoteBar = require("gzreader_notebar")
    local icons = {}
    if self:canDraw() then icons[#icons + 1] = { "draw", "pen", function() self:openDrawing() end, true } end
    -- (the note's own: photo, tag, space, who can see it; the drawing screen has the same)
    for _i, ic in ipairs(NoteBar.noteIcons(self:noteIconActions())) do icons[#icons + 1] = ic end
    icons[#icons + 1] = { "options", "more", function() self:barOptions() end, true, always = true }
    local bar, buttons = NoteBar.build{
        width = sw, height = self.title_h, title = self.bar_title, hint = table.concat(hint, " \u{00B7} "),
        -- (✕: leaves, asking Save or Discard when something changed; the Back key saves)
        back = function() self:onCloseDialog(true) end, back_icon = "close",
        icons = icons,
        action = { "done", _("Done"), function() self:save() end, true },
        -- (← isn't guarded; the rest wait out a slow tap on the drawing screen's Done)
        tap = function(w, fn, guarded) return guarded and self:topTap(w, fn) or tapTarget(w, fn) end,
    }
    self.bar_buttons = buttons
    return bar
end

--- Whether the editor is still open (saving closes it).
function Editor:isShown()
    for _i, w in ipairs(UIManager._window_stack or {}) do if w.widget == self then return true end end
    return false
end

--- Archive this note (the ⋮ menus here and on the drawing screen): changes
--- saved first (queued before the archive), the editor closed, the note
--- off the board. A note not sent yet can't be archived (it says so).
function Editor:archiveNote()
    local Notes = require("gzreader_notes")
    local m = self.memo
    if not (m and m.name) then return Notes.archive(self.plugin, m or {}, true) end
    if self:isShown() and self:changed() then self:save() end
    if self:isShown() then UIManager:close(self, "full") end
    Log.info("notes: a note archived from its editor")
    return Notes.archive(self.plugin, m, true)
end

--- Delete this note (asked first): what wasn't saved is dropped, the
--- drawing screen (`screen`, when it's open) and the editor closed.
function Editor:deleteNote(screen)
    local Notes = require("gzreader_notes")
    return Notes.confirmDelete(self.plugin, self.memo, function()
        if screen then screen:close() end
        self:dropDrawing()
        if self:isShown() then UIManager:close(self, "full") end
        UIManager:setDirty("all", "full")
        Log.info("notes: a note deleted from its editor")
    end)
end

--- The top bar's ⋮: who can see the note, its space, Draw, Archive, Delete, Close.
function Editor:barOptions()
    local dialog
    local function run(fn) return function() UIManager:close(dialog); fn() end end
    local rows = {
        { { text = _("Add a block (heading, quote, table…)"), align = "left", callback = run(function() self:blockMenu() end) } },
        { { text = T(_("Who can see it: %1"), NoteEditor.VIS_LABEL[self.visibility] or ""), align = "left",
            callback = run(function() self:onShortcut("V") end) } },
    }
    if self.has_spaces then
        rows[#rows + 1] = { { text = T(_("Space: %1"), self:spaceLabel()), align = "left", callback = run(function() self:pickSpace() end) } }
    end
    if self:canDraw() then
        rows[#rows + 1] = { { text = self:hasDrawing() and self:drawingLabel() or _("Draw"), align = "left", callback = run(function() self:openDrawing() end) } }
    end
    if self.plugin and require("gzreader_voicenote").available(self.plugin) then
        rows[#rows + 1] = { { text = _("Record a voice note"), align = "left", callback = run(function() self:recordVoice() end) } }
    end
    if self:changed() then
        -- (Back saves: this leaves without it)
        rows[#rows + 1] = { { text = _("Discard changes"), align = "left", callback = run(function() self:discard() end) } }
    end
    if self.memo then
        rows[#rows + 1] = { { text = _("Archive note"), align = "left", callback = run(function() self:archiveNote() end) } }
        rows[#rows + 1] = { { text = _("Delete note…"), align = "left", callback = run(function() self:deleteNote() end) } }
    end
    rows[#rows + 1] = { { text = _("Close"), align = "left", callback = run(function() self:onCloseDialog() end) } }
    dialog = ButtonDialog:new{ title = _("Note"), buttons = rows }
    if self.keys_bar then
        -- (a keyboard Kindle: each row has its letter, as the menus on the board and an opened note)
        local letters = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
        if letters then pcall(letters, dialog) end
    end
    self.options_dialog = dialog
    self:keyboardAside(dialog)
    UIManager:show(dialog)
    return dialog
end

function Editor:redraw()
    self:drawChrome()
    UIManager:setDirty(self, function() return "ui", self:area() end)
end

--- The toolbar's tools: the Markdown ones (keyboard Kindles, a quick note's window). The
--- formatted page has none in a row: its bar comes up at the selection.
--- (A keyboard Kindle's formatted page keeps the row: there's nothing to tap or hold on.)
function Editor:tools() return (self.rich and self.touch) and {} or NoteEditor.TOOLS end

--- The note's sheets shown in the editor: { page (its number), path (its picture, if it's here) }.
function Editor:sheets()
    local Memos = require("gzreader_memos")
    local out = {}
    if self.pages then
        for _i, p in ipairs(self.pages) do
            if not p.removed then out[#out + 1] = { page = #out + 1, path = p.path or (p.att and Memos.filePath(p.att)) } end
        end
    else
        for i, att in ipairs(self.drawing_atts or {}) do out[i] = { page = i, path = Memos.filePath(att) } end
    end
    return out
end

NoteEditor.STRIP_THUMBS = 3 -- sheets pictured in the editor's strip (the rest: "… of n")
NoteEditor.STRIP_PHOTOS = 3 -- photos pictured there (the rest: "+n", a list)

--- The formatted page's row under the title: the note's sheets as small pictures (a tap
--- opens that page to draw on), their count, and "New sheet" for a note without any.
--- Without drawing (not connected, a pen-less Kindle): how formatting works.
--- With the top bar (touch): only the small pictures; ✎ and + Photos are its icons.
function Editor:sheetStrip(width)
    local row = HorizontalGroup:new{ align = "center" }
    local sheets = self:sheets()
    self.strip = { thumbs = 0, label = nil }
    local function label(text, bold, gray)
        return TextWidget:new{ text = text, face = Font:getFace("cfont", 15), bold = bold,
            fgcolor = gray and Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_BLACK, max_width = math.floor(width * 0.6) }
    end
    if #sheets == 0 and not self:canDraw() then
        row[1] = label(_("Hold a word to format it. Drag to choose more."), false, true)
        return row
    end
    local th = self.tool_h - S(8)
    local tw = math.floor(th * 0.77)
    if self:canDraw() or #sheets > 0 then
        local Sticky = require("gzreader_sticky")
        local ImageWidget = require("ui/widget/imagewidget")
        for i, sh in ipairs(sheets) do
            if i > NoteEditor.STRIP_THUMBS then break end
            local bb = sh.path and Sticky.picture(sh.path, tw - 2, th - 2, 1)
            local inside = bb and ImageWidget:new{ image = bb, image_disposable = true }
                or TextWidget:new{ text = tostring(sh.page), face = Font:getFace("cfont", 14), fgcolor = Blitbuffer.COLOR_DARK_GRAY }
            local cell = FrameContainer:new{ width = tw, height = th, padding = 0, margin = 0, bordersize = Size.border.thin,
                background = Blitbuffer.COLOR_WHITE, CenterContainer:new{ dimen = Geom:new{ w = tw - 2, h = th - 2 }, inside } }
            row[#row + 1] = self:canDraw() and tapTarget(cell, function() self:openDrawing(sh.page) end) or cell
            row[#row + 1] = HorizontalSpan:new{ width = S(6) }
            self.strip.thumbs = self.strip.thumbs + 1
        end
    end
    local text
    if #sheets == 0 then text = "\u{270E} " .. _("Draw")
    elseif #sheets == 1 then text = "\u{270E} " .. _("1 sheet")
    else text = "\u{270E} " .. T(_("%1 sheets"), #sheets) end
    self.strip.label = text
    local chip = FrameContainer:new{ padding = S(6), radius = S(6), bordersize = self:canDraw() and Size.border.thick or 0,
        label(text, true) }
    local bar_icons = self.save_top -- (the top bar has ✎ and + Photos)
    if not bar_icons then
        row[#row + 1] = self:canDraw() and tapTarget(chip, function() self:openDrawing() end) or chip
    end
    -- the note's photos (attached, put in the text here, or to be attached): small pictures,
    -- a tap for what to do with one; then + Photos (Immich)
    local photos = self:photoList()
    self.strip.photo_thumbs = 0
    if #photos > 0 then
        local Sticky = require("gzreader_sticky")
        local ImageWidget = require("ui/widget/imagewidget")
        row[#row + 1] = HorizontalSpan:new{ width = S(8) }
        for i, ph in ipairs(photos) do
            if i > NoteEditor.STRIP_PHOTOS then break end
            local here = ph.path and lfs.attributes(ph.path, "mode") == "file"
            local voice = ph.file and ph.file.voice
            if voice then
                -- (a voice note: no picture; a chip with how long it is)
                local chip_w = FrameContainer:new{ padding = S(6), radius = S(6), bordersize = Size.border.thin, background = Blitbuffer.COLOR_WHITE,
                    label("\u{266A} " .. require("gzreader_voicenote").clock(ph.file.seconds), true) }
                row[#row + 1] = tapTarget(chip_w, function() self:photoActions(ph) end)
                row[#row + 1] = HorizontalSpan:new{ width = S(6) }
                self.strip.voice_notes = (self.strip.voice_notes or 0) + 1
                goto next_photo
            end
            if not here and ph.att and self.immich then
                -- (not on the Kindle yet: fetched, then drawn)
                require("gzreader_notes").fetchFile(self.immich, ph.att, function() if not self.closed then self:redraw() end end)
            end
            local bb = here and Sticky.picture(ph.path, th - 2, th - 2)
            local inside = bb and ImageWidget:new{ image = bb, image_disposable = true }
                or TextWidget:new{ text = "\u{2026}", face = Font:getFace("cfont", 14), fgcolor = Blitbuffer.COLOR_DARK_GRAY }
            local cell = FrameContainer:new{ width = th, height = th, padding = 0, margin = 0,
                bordersize = ph.in_text and Size.border.thick or Size.border.thin,
                background = Blitbuffer.COLOR_WHITE, CenterContainer:new{ dimen = Geom:new{ w = th - 2, h = th - 2 }, inside } }
            row[#row + 1] = tapTarget(cell, function() self:photoActions(ph) end)
            row[#row + 1] = HorizontalSpan:new{ width = S(6) }
            self.strip.photo_thumbs = self.strip.photo_thumbs + 1
            ::next_photo::
        end
        if #photos > NoteEditor.STRIP_PHOTOS then
            row[#row + 1] = tapTarget(label("+" .. (#photos - NoteEditor.STRIP_PHOTOS), true, true), function() self:photosMenu() end)
        end
    end
    if self.immich and not bar_icons then
        -- photos from Immich (as the Memos fork's Insert image → From Immich): in the text or attached, asked each time
        local ptext = "+ " .. _("Photos")
        self.strip.photos = ptext
        row[#row + 1] = HorizontalSpan:new{ width = S(8) }
        row[#row + 1] = tapTarget(FrameContainer:new{ padding = S(6), radius = S(6), bordersize = Size.border.thick, label(ptext, true) },
            function() self:addPhotos() end)
    end
    if #sheets == 0 and #photos == 0 and (bar_icons or not self.immich) then
        row[#row + 1] = HorizontalSpan:new{ width = bar_icons and 0 or S(10) }
        row[#row + 1] = TextWidget:new{ text = _("Hold a word to format it"), face = Font:getFace("cfont", 13),
            fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = math.max(S(40), width - (bar_icons and 0 or chip:getSize().w) - S(14)) }
    end
    return row
end

--- The note as Markdown (formatted: written back as Memos' rich editor writes it).
function Editor:text()
    if self.rich then return require("gzreader_blocks").write(self.doc) end
    return self.input:getText() or ""
end

function Editor:apply(new_text, cursor)
    self.input:setText(new_text, true)
    self.input.is_text_edited = true
    self.input:moveCursorToCharPos(cursor)
    UIManager:setDirty(self, function() return "ui", self:area() end)
end

function Editor:useTool(i)
    if self.rich and self.touch then
        return self:save() -- (its row has only Save: formatting is the bar at the selection)
    end
    local t = NoteEditor.TOOLS[i]
    if not t then return self:save() end
    if t.id == "block" then
        self.last_tool = i
        return self:blockMenu()
    end
    if self.rich then
        -- a keyboard Kindle's formatted page: the tool on the cursor's line or word (or the selection)
        self.last_tool = i
        if t.id == "tag" then return self:pickTag() end
        self.input:useTool(NoteEditor.RICH_ID[t.id] or t.id)
        return self:backToText()
    end
    local pos = self.input.charpos or (#self.input.charlist + 1)
    self.last_tool = i
    if t.prefix then
        self:apply(NoteEditor.applyPrefix(self:text(), pos, t))
    elseif t.wrap then
        self:apply(NoteEditor.applyWrap(self:text(), pos, t.wrap))
    elseif t.id == "tag" then
        return self:pickTag(pos)
    end
    self:backToText()
end

--- The text box loses / gets back the keys without being rebuilt (InputText's
--- unfocus / focus redo the text box: its cursor would vanish and a long
--- note would scroll), so the cursor stays where it is, visible.
function Editor:textKeys(on)
    self.input.focused = on
    if self.input._frame_textwidget then
        self.input._frame_textwidget.color = on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY
    end
end

function Editor:backToText()
    self.focus_tool = nil
    self:textKeys(true)
    self:redraw()
    if self.dpad and self.input then self.input:onShowKeyboard() end
end

--- Memos' "/" menu: Heading 1–4, the lists, Quote, Callout (then its kind),
--- Collapsible section, Code block, Table, Divider. `o.slash`: opened by a
--- "/" just typed on an empty line (taken out when something is chosen,
--- kept when the menu is closed, as in Memos).
function Editor:blockMenu(o)
    o = o or {}
    local Blocks = require("gzreader_blocks")
    local dialog
    local rows = {}
    local function pick(id, callout)
        UIManager:close(dialog)
        self:addBlock(id, callout, o.slash)
    end
    for _i, m in ipairs(Blocks.MENU) do
        rows[#rows + 1] = { { text = NoteEditor.BLOCK_LABELS[m.id] or m.id, align = "left", callback = function()
            if m.card then
                -- a card made as a card (the card editor), then put in as the Markdown GZreader writes
                UIManager:close(dialog)
                self.block_dialog = nil
                return require("gzreader_flashdeck").makeForMenu(m.id, self:text(), function(md)
                    if md then self:addBlock(m.id, md, o.slash) else self:backToText() end
                end)
            end
            if m.id ~= "callout" then return pick(m.id) end
            UIManager:close(dialog)
            local kinds = {}
            for _k, c in ipairs(Blocks.CALLOUTS) do
                kinds[#kinds + 1] = { { text = NoteEditor.CALLOUT_LABELS[c] or c, align = "left", callback = function() pick("callout", c) end } }
            end
            dialog = ButtonDialog:new{ title = _("Callout"), buttons = kinds,
                tap_close_callback = function() self:backToText() end }
            self.block_dialog = dialog
            self:keyboardAside(dialog)
            UIManager:show(dialog)
        end } }
    end
    dialog = ButtonDialog:new{ title = _("Add a block"), buttons = rows, rows_per_page = 8,
        tap_close_callback = function() self:backToText() end }
    if self.keys_bar or not self.touch then
        local letters = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
        if letters then pcall(letters, dialog) end
    end
    self.block_dialog = dialog
    self:keyboardAside(dialog)
    UIManager:show(dialog)
    return dialog
end

--- Adds Memos' block `id` (`callout`: its kind) at the cursor (`slash`: a "/"
--- just typed before it is taken out first).
function Editor:addBlock(id, callout, slash)
    Log.info("notes: a block added:", id)
    if self.rich and self.rich_input then
        self.rich_input:addBlock(id, callout, slash)
        local m = require("gzreader_blocks").menuItem(id)
        if m and m.card then
            -- (read again, so the card shows as its folded section)
            self.rich_input:setText(self.rich_input:getText())
        end
    elseif self.input then
        local pos = self.input.charpos or (#(self.input.charlist or {}) + 1)
        self:apply(NoteEditor.insertBlock(self:text(), pos, id, callout, slash))
    end
    self:backToText()
end

--- `o.quiet` (from the drawing screen): the tag goes in where the cursor was (at
--- the end in the plain box) and the keyboard stays away; o.on_done(tag) after.
function Editor:pickTag(pos, o)
    o = o or {}
    local dialog
    local rows = {}
    local function insert(tag)
        tag = NoteEditor.cleanTag(tag)
        if tag ~= "" and self.rich then self.input:insertTag(tag)
        elseif tag ~= "" then
            self:apply(NoteEditor.insertTag(self:text(), pos or (#util.splitToChars(self:text()) + 1), tag))
        end
        if o.quiet then
            self.focus_tool = nil
            if o.on_done then o.on_done(tag) end
            return
        end
        self:backToText()
    end
    for i, t in ipairs(self.tags or {}) do
        if i > 9 then break end
        rows[#rows + 1] = { { text = "#" .. t.tag, align = "left", callback = function() UIManager:close(dialog); insert(t.tag) end } }
    end
    rows[#rows + 1] = { { text = _("New tag…"), align = "left", callback = function()
        UIManager:close(dialog)
        local InputDialog = require("ui/widget/inputdialog")
        local d
        d = InputDialog:new{ title = _("New tag"), input = "", input_hint = _("e.g. travel or books/to-read"),
            buttons = { { { text = _("Cancel"), id = "close", callback = function()
                    UIManager:close(d)
                    if not o.quiet then self:backToText() end
                end },
                { text = _("Add"), is_enter_default = true, callback = function()
                    local v = d:getInputText()
                    UIManager:close(d)
                    insert(v)
                end } } } }
        self:keyboardAside(d)
        UIManager:show(d)
        d:onShowKeyboard()
    end } }
    dialog = ButtonDialog:new{ title = _("Add a tag"), buttons = rows }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    if not o.quiet then self:keyboardAside(dialog) end
    UIManager:show(dialog)
    return dialog
end

--- Alt + key (from the text box or the toolbar). True when it was ours.
function Editor:onShortcut(k)
    if k == "S" then self:save(); return true end
    if k == "V" then
        self.visibility = NoteEditor.nextVisibility(self.visibility, self.space)
        self:redraw()
        return true
    end
    if k == "A" and self.has_spaces then self:pickSpace(); return true end
    if k == "M" and self.keys_bar then self:barOptions(); return true end
    -- (the formatted page: Alt+X ticks the checklist item the cursor is on)
    if k == "X" and self.rich and self.keys_bar then return self.input:tickHere() end
    for i, t in ipairs(NoteEditor.TOOLS) do
        if t.key == k then self:useTool(i); return true end
    end
    return false
end

function Editor:onToolDown()
    -- the text box passes ▼ on from its last line
    if not self.focus_tool then
        self.focus_tool = self.last_tool or 1
        self:textKeys(false)
        self:redraw()
    end
    return true
end

--- Menu: to the toolbar and back; the cursor stays where it is in the text.
function Editor:onToolbarToggle()
    if self.focus_tool then
        self:backToText()
    else
        -- (Kindle 4: the keyboard steps aside while on the toolbar)
        if self.dpad and self.input then self.input:onCloseKeyboard() end
        self:onToolDown()
    end
    return true
end

--- The toolbar's last cell: Save, then (Kindle 4) who can see the note and
--- its space.
function Editor:lastTool()
    if not self.dpad then return #NoteEditor.TOOLS + 1 end
    return #NoteEditor.TOOLS + (self.has_spaces and 3 or 2)
end

function Editor:onToolUp()
    if self.focus_tool then self:backToText() end
    return true
end

function Editor:onToolLeft()
    if not self.focus_tool then return false end
    self.focus_tool = self.focus_tool > 1 and self.focus_tool - 1 or self:lastTool()
    self:redraw()
    return true
end

function Editor:onToolRight()
    if not self.focus_tool then return false end
    self.focus_tool = self.focus_tool < self:lastTool() and self.focus_tool + 1 or 1
    self:redraw()
    return true
end

function Editor:onToolPress()
    if not self.focus_tool then return false end
    if self.focus_tool == #NoteEditor.TOOLS + 2 then self:onShortcut("V"); return true end
    if self.focus_tool == #NoteEditor.TOOLS + 3 then self:onShortcut("A"); return true end
    self:useTool(self.focus_tool)
    return true
end

function Editor:onKeyPress(key)
    -- on the toolbar, Alt shortcuts still work; typing goes back to the text
    if self.focus_tool and key.modifiers and key.modifiers.Alt and self:onShortcut(key.key) then return true end
    local r = InputContainer.onKeyPress(self, key)
    if r then return r end
    if self.focus_tool and type(key.key) == "string" and #key.key == 1 then
        self:backToText()
        return self.input:onKeyPress(key)
    end
    return r
end

function Editor:changed()
    return self:text() ~= self.original or self.visibility ~= self.original_vis or self.space ~= self.original_space
        or #self:drawingChanges() > 0 or self.pages_reordered == true or #(self.photos or {}) > 0
        or #(self.sent or {}) > 0 or #(self.dropped or {}) > 0 or #(self.unsent or {}) > 0 or self.voice_text ~= nil
end

-- ------------------------------------------------------------------ voice notes

--- Records a voice note (gzreader_voicenote.lua): the recording goes with
--- the note as an attachment, and Memos' transcription of it is added to
--- the note's text. `screen`: the drawing screen it was asked from (the
--- editor is under it).
function Editor:recordVoice(screen)
    local Voice = require("gzreader_voicenote")
    local plugin = self.plugin
    if self.vk and self.input and self.input.onCloseKeyboard then pcall(self.input.onCloseKeyboard, self.input) end
    local function shown()
        if screen and not screen._closed then screen:barChanged() elseif not self.closed and not self.popup_only then self:redraw() end
    end
    Voice.record(plugin, { owner = self, on_done = function(file)
        if self.closed or self.saved then os.remove(file.path); return end
        self.photos = self.photos or {}
        self.photos[#self.photos + 1] = file
        Log.info("notes: editor: a voice note to go with the note,", math.floor(file.seconds + 0.5), "s")
        shown()
        if not Voice.transcribes(plugin) then return end
        Voice.transcribe(plugin, file, function(text)
            if not text then return end
            if self.closed or self.saved then
                -- (the note was saved meanwhile: the recording went with it)
                Log.info("notes: editor: a transcript came after the note was saved; not added")
                return
            end
            if not Voice.keepsRecording(plugin) then
                for i, f in ipairs(self.photos or {}) do if f == file then table.remove(self.photos, i); break end end
                os.remove(file.path)
            end
            self:addTranscript(text, screen)
            shown()
        end, { quiet = true })
    end })
end

--- A recording's transcript added to the note's text (at its end, before a
--- last line of tags). Under the drawing screen, or a note that is only its
--- drawing: kept, and added when the text shows again or the note is saved.
function Editor:addTranscript(text, screen)
    local Voice = require("gzreader_voicenote")
    if (screen and not screen._closed) or self.popup_only or not (self.input or self.rich_input) then
        self.voice_text = Voice.appendTranscript(self.voice_text or "", text)
        return
    end
    local new = Voice.appendTranscript(self:text(), text)
    if self.rich then
        local ok, doc = pcall(require("gzreader_blocks").parse, new)
        if not ok then
            self.voice_text = Voice.appendTranscript(self.voice_text or "", text)
            return
        end
        self.doc = doc
        self:gzRelayout() -- (the page laid out again with it)
        UIManager:setDirty(self, "ui")
    else
        self.input:setText(new, true)
        self.input.is_text_edited = true
        UIManager:setDirty(self, function() return "ui", self:area() end)
    end
end

--- Transcripts that came while the text wasn't showing: into the text now.
function Editor:flushVoice()
    local text = self.voice_text
    if not text or self.popup_only or self.closed then return end
    self.voice_text = nil
    self:addTranscript(text)
end

-- ------------------------------------------------------------------ photos

--- The note's photos as the editor shows them: { kind = "att" (the note's, in Memos),
--- "sent" (put in the text here: sent already) or "new" (to be attached at Save),
--- att, path (its file here), filename, in_text }.
function Editor:photoList()
    local Memos = require("gzreader_memos")
    local text = self:text()
    local out = {}
    local dropped = {}
    for _i, n in ipairs(self.dropped or {}) do dropped[n] = true end
    local function inText(att)
        local uid = tostring(att.name):match("attachments/(.+)$")
        return uid ~= nil and text:find("/file/attachments/" .. uid, 1, true) ~= nil
    end
    for _i, a in ipairs(self.photo_atts or {}) do
        if not dropped[a.name] then
            out[#out + 1] = { kind = "att", att = a, path = Memos.filePath(a), filename = a.filename, in_text = inText(a) }
        end
    end
    for _i, a in ipairs(self.sent or {}) do
        out[#out + 1] = { kind = "sent", att = a, path = Memos.filePath(a), filename = a.filename, in_text = inText(a) }
    end
    for _i, f in ipairs(self.photos or {}) do
        out[#out + 1] = { kind = "new", file = f, path = f.path, filename = f.filename, in_text = false }
    end
    return out
end

--- Photos from Immich (gzreader_immichpick.lua): asked each time whether they
--- go in the text, at the cursor (as Insert image does in Memos), or with
--- the note as attachments (as Insert image → From Immich does).
function Editor:addPhotos()
    if self.vk and self.input and self.input.onCloseKeyboard then self.input:onCloseKeyboard() end
    require("gzreader_immichpick").show(self.immich, { on_pick = function(files)
        if self.closed then for _i, f in ipairs(files) do os.remove(f.path) end; return end
        local dialog
        local function attach()
            UIManager:close(dialog)
            self.photos = self.photos or {}
            for _i, f in ipairs(files) do self.photos[#self.photos + 1] = f end
            Log.info("notes: editor:", #files, "photo(s) from Immich to go with the note")
            self:redraw()
        end
        dialog = ButtonDialog:new{
            title = #files == 1 and _("Where does the photo go?") or T(_("Where do the %1 photos go?"), #files),
            buttons = {
                { { text = _("In the text, at the cursor"), align = "left", callback = function()
                    UIManager:close(dialog)
                    self:putInText(files)
                end } },
                { { text = _("With the note, as attachments"), align = "left", callback = attach } },
            },
            tap_close_callback = attach, -- (closed without a choice: kept, as attachments)
        }
        UIManager:show(dialog)
    end })
end

--- Photos (picked files) put in the text at the cursor: each is sent to
--- Memos now (Memos wants a picture in a note's text to be one of its
--- attachments: a note in Memos gets them at once, a new one is made with
--- them), then its line goes in. One that can't be sent stays to be attached.
function Editor:putInText(files)
    local Memos = require("gzreader_memos")
    local Notes = require("gzreader_notes")
    local InfoMessage = require("ui/widget/infomessage")
    local c = Notes.client(self.immich)
    local busy = require("gzreader_noticebar").message(InfoMessage, { text = T(_("Sending %1 photo(s)…"), #files), timeout = 0 })
    UIManager:show(busy)
    UIManager:forceRePaint()
    local lines, failed = {}, {}
    for _i, f in ipairs(files) do
        local att, err = c:uploadAttachment(f.path, f.filename, self.memo and self.memo.name or nil, f.type)
        if att then
            att.type = att.type or f.type
            -- (shown here at once, and on the note's page without fetching it again)
            local src = io.open(f.path, "rb")
            local data = src and src:read("*a")
            if src then src:close() end
            local dst = data and io.open(Memos.filePath(att), "wb")
            if dst then dst:write(data); dst:close() end
            os.remove(f.path)
            self.sent = self.sent or {}
            self.sent[#self.sent + 1] = att
            lines[#lines + 1] = require("gzreader_sticky").pictureLine(att)
        else
            Log.warn("notes: a photo for the text not sent:", tostring(err))
            failed[#failed + 1] = f
        end
    end
    UIManager:close(busy)
    if #lines > 0 then self:insertLines(lines) end
    if #failed > 0 then
        self.photos = self.photos or {}
        for _i, f in ipairs(failed) do self.photos[#self.photos + 1] = f end
        UIManager:show(InfoMessage:new{ text = _("Couldn't send the photo to Memos now: it goes with the note as an attachment instead."), timeout = 4 })
    end
    Log.info("notes: editor:", #lines, "photo(s) put in the text")
    self:redraw()
end

--- Lines put in the text at the cursor: after the paragraph the cursor is
--- in (the formatted page: each a picture of its own), or where the cursor is.
function Editor:insertLines(lines)
    if self.rich and self.rich_input and self.doc then
        local Blocks = require("gzreader_blocks")
        local ri = self.rich_input
        local cur = ri.cur and ri.cur.b
        local idx = #self.doc.blocks
        for k, b in ipairs(self.doc.blocks) do if b == cur then idx = k end end
        local last
        for k, line in ipairs(lines) do
            last = { kind = "image", chars = Blocks.chars(line), marks = {}, dirty = true }
            table.insert(self.doc.blocks, idx + k, last)
        end
        ri.cur = { b = last, i = #last.chars + 1 }
        ri.anchor = nil
        ri:update("structure")
    elseif self.input then
        self.input:addChars("\n" .. table.concat(lines, "\n") .. "\n")
    end
end

--- Takes the lines showing attachment `att` out of the text.
function Editor:removeFromText(att)
    local uid = tostring(att.name):match("attachments/(.+)$")
    if not uid then return end
    local needle = "/file/attachments/" .. uid
    if self.rich and self.rich_input and self.doc then
        local kept = {}
        for _i, b in ipairs(self.doc.blocks) do
            if not (b.kind == "image" and table.concat(b.chars):find(needle, 1, true)) then kept[#kept + 1] = b end
        end
        if #kept == 0 then kept[1] = require("gzreader_blocks").new("paragraph") end
        self.doc.blocks = kept
        local still = false
        for _i, b in ipairs(kept) do if b == (self.rich_input.cur and self.rich_input.cur.b) then still = true end end
        if not still then self.rich_input.cur = { b = kept[#kept], i = #kept[#kept].chars + 1 } end
        self.rich_input.anchor = nil
        self.rich_input:update("structure")
    elseif self.input then
        local out = {}
        for line in ((self:text() or "") .. "\n"):gmatch("(.-)\n") do
            if not line:find(needle, 1, true) then out[#out + 1] = line end
        end
        if out[#out] == "" then table.remove(out) end
        self.input:setText(table.concat(out, "\n"), true)
        self.input.is_text_edited = true
    end
end

--- A tap on one of the note's photos: what to do with it.
function Editor:photoActions(ph)
    local dialog
    local rows = {}
    local function close() UIManager:close(dialog) end
    if ph.file and ph.file.voice then
        -- (a voice note recorded here: listened to, or taken off)
        local file = ph.file
        dialog = ButtonDialog:new{ title = T(_("Voice note, %1"), require("gzreader_voicenote").clock(file.seconds)), buttons = {
            { { text = _("Play"), align = "left", callback = function()
                close()
                require("gzreader_voiceplay").play(file.path, { title = _("Voice note"), name = file.name })
            end } },
            { { text = _("Take it off (not attached)"), align = "left", callback = function()
                close()
                for i, f in ipairs(self.photos or {}) do if f == file then table.remove(self.photos, i); break end end
                os.remove(file.path)
                self:redraw()
            end } },
            { { text = _("Keep it"), align = "left", callback = close } },
        } }
        self:keyboardAside(dialog)
        return UIManager:show(dialog)
    end
    if ph.kind == "new" then
        rows[#rows + 1] = { { text = _("Put it in the text, at the cursor"), align = "left", callback = function()
            close()
            for i, f in ipairs(self.photos or {}) do if f == ph.file then table.remove(self.photos, i); break end end
            self:putInText({ ph.file })
        end } }
        rows[#rows + 1] = { { text = _("Take it off (not attached)"), align = "left", callback = function()
            close()
            for i, f in ipairs(self.photos or {}) do if f == ph.file then table.remove(self.photos, i); break end end
            os.remove(ph.file.path)
            self:redraw()
        end } }
    else
        if ph.in_text then
            rows[#rows + 1] = { { text = _("Take it out of the text (keep it attached)"), align = "left", callback = function()
                close(); self:removeFromText(ph.att); self:redraw()
            end } }
        else
            rows[#rows + 1] = { { text = _("Put it in the text, at the cursor"), align = "left", callback = function()
                close(); self:insertLines({ require("gzreader_sticky").pictureLine(ph.att) }); self:redraw()
            end } }
        end
        rows[#rows + 1] = { { text = _("Remove it from the note…"), align = "left", callback = function()
            close()
            local ConfirmBox = require("ui/widget/confirmbox")
            UIManager:show(ConfirmBox:new{
                text = T(_("Take %1 off the note? It's deleted in Memos when you save."), ph.filename or _("this photo")),
                ok_text = _("Remove"),
                ok_callback = function() self:removePhoto(ph) end,
            })
        end } }
    end
    rows[#rows + 1] = { { text = _("Show it"), align = "left", callback = function()
        close()
        local RenderImage = require("ui/renderimage")
        local ok, bb = pcall(RenderImage.renderImageFile, RenderImage, ph.path, false)
        if ok and bb then
            UIManager:show(require("ui/widget/imageviewer"):new{ image = bb, image_disposable = true, with_title_bar = false, fullscreen = true })
        end
    end } }
    dialog = ButtonDialog:new{ title = ph.filename or _("Photo"), buttons = rows }
    self:keyboardAside(dialog)
    UIManager:show(dialog)
end

--- Removes a photo of the note (its line in the text too); deleted in Memos at Save.
function Editor:removePhoto(ph)
    self:removeFromText(ph.att)
    if ph.kind == "att" then
        self.dropped = self.dropped or {}
        self.dropped[#self.dropped + 1] = ph.att.name
    else
        for i, a in ipairs(self.sent or {}) do if a == ph.att then table.remove(self.sent, i); break end end
        self.unsent = self.unsent or {} -- (sent when picked: deleted at Save, or when the edit is left)
        self.unsent[#self.unsent + 1] = ph.att.name
    end
    Log.info("notes: editor: a photo removed from the note")
    self:redraw()
end

--- "+n": all of the note's photos, a tap for what to do with one.
function Editor:photosMenu()
    local dialog
    local rows = {}
    for _i, ph in ipairs(self:photoList()) do
        rows[#rows + 1] = { { text = (ph.in_text and "\u{25A3}  " or "\u{25A1}  ") .. tostring(ph.filename), align = "left", callback = function()
            UIManager:close(dialog); self:photoActions(ph)
        end } }
    end
    dialog = ButtonDialog:new{ title = _("The note's photos (\u{25A3} in the text)"), buttons = rows }
    self:keyboardAside(dialog)
    UIManager:show(dialog)
end

--- What Save does with the photos: { added = { att } (sent here, kept with the note),
--- drop = { names } (to delete in Memos: removed here, or sent here and taken out) }.
function Editor:photoChanges()
    local out = { added = {}, drop = {} }
    for _i, a in ipairs(self.sent or {}) do out.added[#out.added + 1] = a end
    for _i, n in ipairs(self.dropped or {}) do out.drop[#out.drop + 1] = n end
    for _i, n in ipairs(self.unsent or {}) do out.drop[#out.drop + 1] = n end
    return out
end

--- The screen turned (a Kindle with auto-rotate, gzreader_rotation.lua): the
--- page (or a quick note's window) laid out again at the new size, keeping
--- what was written, who can see it, its space and its drawings.
function Editor:gzRelayout()
    local keep = {}
    for _i, k in ipairs({ "visibility", "space", "original", "original_vis", "original_space", "pages", "pages_reordered", "saved", "photos", "sent", "dropped", "unsent" }) do
        keep[k] = self[k]
    end
    local text = not self.rich and self:text() or nil
    local edited = self.input and self.input.is_text_edited
    if self.input and self.input.onCloseKeyboard then pcall(self.input.onCloseKeyboard, self.input) end
    if self.input and self.input.free then pcall(self.input.free, self.input) end
    self._gz_doc = self.rich and self.doc or nil
    self.rich_input, self.input = nil, nil
    self:init()
    self._gz_doc = nil
    for k, v in pairs(keep) do self[k] = v end
    if text and self.input and self.input.setText then
        self.input:setText(text, true)
        self.input.is_text_edited = edited
    end
    self:drawChrome()
    if self.vk then UIManager:nextTick(function() if self.input then self:keyboardBack() end end) end
end
require("gzreader_rotation").follow(Editor, Editor.gzRelayout)

--- Draw: on touch Kindles, when the caller allows it (a new note, or one
--- already in Memos: its drawing, or a first one).
function Editor:canDraw()
    return self.touch and self.can_draw == true
end

--- The Draw chip: Draw, Drawing, or Drawings (n).
function Editor:drawingLabel()
    local n = self:drawingCount()
    if n == 0 then return "\u{270E} " .. _("Draw") end
    if n == 1 then return "\u{270E} " .. _("Drawing") end
    return "\u{270E} " .. T(_("Drawings (%1)"), n)
end

--- The note has drawings (drawn here, or its own from Memos, not taken off): how many.
function Editor:drawingCount()
    if not self.pages then return #(self.drawing_atts or {}) end
    local n = 0
    for _i, p in ipairs(self.pages) do if not p.removed then n = n + 1 end end
    return n
end
function Editor:hasDrawing() return self:drawingCount() > 0 end

--- What Save sends about the drawings: { att, path, filename } for each
--- drawn or edited, { att, removed = true } for each taken off.
function Editor:drawingChanges()
    local out = {}
    for _i, p in ipairs(self.pages or {}) do
        if p.removed and p.att then out[#out + 1] = { att = p.att, removed = true }
        elseif p.changed and p.path then out[#out + 1] = { att = p.att, path = p.path, filename = p.filename } end
    end
    -- the pages' order (Memos lists a note's attachments newest first: put back in this order;
    -- pages only moved: their order alone)
    if #out > 0 or self.pages_reordered then
        out.order = {}
        for _i, p in ipairs(self.pages or {}) do
            local f = p.filename or (p.att and p.att.filename)
            if not p.removed and f then out.order[#out.order + 1] = f end
        end
    end
    return out
end

--- The note's name: its first line of words, without Markdown's marks (nil when it has none yet).
function Editor:heading()
    for line in (self:text() or ""):gmatch("[^\n]+") do
        local t = line:gsub("^%s*#+%s*", ""):gsub("^%s*[-*]%s+%[.%]%s*", ""):gsub("^%s*[-*>]%s+", ""):gsub("[*_`]", "")
        t = t:gsub("^%s+", ""):gsub("%s+$", "")
        if t ~= "" and t ~= "&nbsp;" then return #t > 48 and (t:sub(1, 48):gsub("[\128-\191]*$", "") .. "…") or t end
    end
end

--- Opens the drawing screen (the note's drawings, or a new page); the
--- keyboard goes away meanwhile and comes back after. `page`: the page to show first.
function Editor:openDrawing(page)
    if self.input and self.input.onCloseKeyboard then pcall(self.input.onCloseKeyboard, self.input) end
    local function back()
        self:flushVoice() -- (a voice note recorded while drawing: its transcript into the text)
        self.drawing_closed_at = Editor.now()
        if self.drawing_rect then
            -- (the sticky drawing closed: the text's window again, the screen cleaned of the drawing's)
            self.drawing_rect = nil
            UIManager:setDirty("all", "ui")
        end
        self:redraw()
        self:keyboardSoon()
    end
    local DrawScreen = require("gzreader_drawscreen")
    if not self.pages then
        -- the note's own drawings, from the copies the Notes tab keeps
        local Memos = require("gzreader_memos")
        local pages = {}
        for _i, att in ipairs(self.drawing_atts or {}) do
            local Drawing = require("gzreader_drawing")
            local scene, err = Drawing.readFile(Memos.filePath(att))
            -- (a drawing that's on the Kindle and can't be read here, made with a newer Memos than this
            -- GZreader reads: the drawing screen shows its picture, says so, and never writes on it)
            if not scene and not Drawing.unreadable(err) then
                Log.warn("notes: drawing not opened:", tostring(err))
                back()
                return UIManager:show(require("ui/widget/infomessage"):new{ timeout = 4,
                    text = err == "no-chunk" and _("This picture isn't a drawing that can be edited.")
                        or _("The drawing isn't on the Kindle yet. Open the note on Wi‑Fi first.") })
            end
            pages[#pages + 1] = { att = att, filename = att.filename }
        end
        self.pages = pages
    end
    local list = self.pages
    if self.floating then
        self.drawing_rect = NoteEditor.stickyRect(Screen:getWidth(), Screen:getHeight(), S)
        -- (the whole screen painted once: the text's window gone, the drawing's shadow and tape there)
        UIManager:setDirty("all", "ui")
    end
    DrawScreen.show{
        plugin = self.plugin, -- (the quick panel, pulled down from the top)
        pages = list,
        draft_id = self.drawing_draft_id,
        choose_paper = not self.floating, -- (a new drawing: which paper first; a sticky note's is blank)
        -- (the quick note: a sticky note of its own to draw on, in a window, not the whole screen)
        pane = self.drawing_rect or nil,
        sticky = self.floating or nil,
        start = page,
        title = self:heading(),
        -- (a new drawing: named and tagged from the drawing screen's top bar, as the Kindle Scribe's notebooks)
        meta = self.popup_only and { title = self.draw_title or "", tags = self.draw_tags or {}, offered = self.tags } or nil,
        no_paper = self.markup_title ~= nil or nil, -- (a book's page marked up: it's the paper)
        immich = self.immich,
        -- (the note's photo, tag, space and who can see it, as in the editor's bar)
        note_icons = function(screen) return self:noteIconActions(screen) end,
        -- (an existing note: Archive note and Delete note… in the drawing screen's ⋮ too)
        note_actions = self.memo and {
            archive = function(screen)
                screen:done() -- (what was drawn is saved first, then the note archived)
                self:archiveNote()
            end,
            delete = function(screen) self:deleteNote(screen) end,
        } or nil,
        on_done = function(res)
            if res.reordered then self.pages_reordered = true end
            res.reordered = nil
            local title, tags = res.title, res.tags
            res.title, res.tags = nil, nil
            self.draw_title, self.draw_tags = title, tags
            self.pages = res
            if self.popup_only then return self:newDrawingDone(title, tags) end
            -- the quick note opened on its drawing (pen Kindles): Done saves the note at once,
            -- unless Aa asked for the typing window, or there's nothing drawn to save
            local after = res.after
            res.after = nil
            if self.draw_first and after ~= "typing" and self:hasDrawing() then
                self.draw_first = nil
                if self.drawing_rect then self.drawing_rect = nil; UIManager:setDirty("all", "ui") end
                return self:save()
            end
            self.draw_first = nil
            back()
        end,
        on_cancel = function()
            if self.drawing_rect then self.drawing_rect = nil; UIManager:setDirty("all", "ui") end
            if #self.pages == 0 and #(self.drawing_atts or {}) == 0 then self.pages = nil end
            -- (the quick note opened on its drawing, and that closed with nothing kept: the quick note closes too)
            if self.draw_first and not self:hasDrawing() and self:text():gsub("%s+$", "") == "" then
                self.draw_first = nil
                return UIManager:close(self, "ui")
            end
            self.draw_first = nil
            -- (a new drawing left at once: nothing to save, the Notes tab again)
            if self.popup_only and not self:hasDrawing() then return UIManager:close(self, "full") end
            -- (a drawing note left without keeping anything: the Notes tab again, the note as it was)
            if self.drawing_note then self:dropDrawing(); return UIManager:close(self, "full") end
            if self.popup_only then return self:newDrawingDone() end
            back()
        end,
    }
end

--- The drawings' new files, gone (a note discarded).
function Editor:dropDrawing()
    for _i, p in ipairs(self.pages or {}) do
        if p.path and p.changed then os.remove(p.path) end
    end
    self.pages = nil
    for _i, f in ipairs(self.photos or {}) do os.remove(f.path) end
    self.photos = nil
    -- photos sent when they were put in the text, and the edit left: deleted in Memos again
    local gone = {}
    for _i, a in ipairs(self.sent or {}) do gone[#gone + 1] = a.name end
    for _i, n in ipairs(self.unsent or {}) do gone[#gone + 1] = n end
    if #gone > 0 and self.immich then require("gzreader_notes").dropAttachments(self.immich, nil, gone) end
    self.sent, self.unsent, self.dropped = nil, nil, nil
end

--- The space chip's text: the note's space, or "No space".
function Editor:spaceLabel()
    if not self.space then return _("No space") end
    return (self.space_title and self.space_title(self.space)) or self.space:match("^spaces/(.+)$") or self.space
end

--- The note's own icons' actions (NoteBar.noteIcons), here and on the drawing
--- screen. `screen` (the drawing screen, when it's in front): its top bar is
--- laid out again after a choice, and the keyboard stays away.
function Editor:noteIconActions(screen)
    local function after() if screen and not screen._closed then screen:barChanged() end end
    return {
        -- (a voice note: a Kindle with a microphone; over the drawing screen too)
        voice = self.plugin and require("gzreader_voicenote").available(self.plugin) and function() self:recordVoice(screen) end or nil,
        photos = self.immich and function()
            if screen then return screen:pickPictures() end
            self:addPhotos()
        end or nil,
        tag = function()
            if screen then return self:pickTag(nil, { quiet = true, on_done = after }) end
            self:pickTag()
        end,
        space = self.has_spaces and function() self:pickSpace({ quiet = screen ~= nil, on_done = after }) end or nil,
        visibility = self.visibility,
        pick_visibility = function() self:pickVisibility({ quiet = screen ~= nil, on_done = after }) end,
    }
end

--- Choose who can see the note (a tap on its icon): the choices Alt+V goes through.
function Editor:pickVisibility(o)
    o = o or {}
    local dialog
    local rows = {}
    for _i, v in ipairs(NoteEditor.visibilities(self.space, self.visibility)) do
        rows[#rows + 1] = { { text = (NoteEditor.VIS_LABEL[v] or v) .. (self.visibility == v and "  \u{2713}" or ""), align = "left",
            callback = function()
                UIManager:close(dialog)
                self.visibility = v
                self:redraw()
                if o.on_done then o.on_done(v) end
            end } }
    end
    dialog = ButtonDialog:new{ title = _("Who can see it"), buttons = rows }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    if not o.quiet then self:keyboardAside(dialog) end
    UIManager:show(dialog)
    return dialog
end

--- Choose the note's space (Alt+A, a tap): No space, or one of yours.
--- (Touch: the on-screen keyboard steps aside while the list is open, or it
--- would hide the list's last rows; it comes back after.)
function Editor:pickSpace(o)
    o = o or {}
    local dialog
    local kb = not o.quiet and self.touch and self.input
    if kb then kb:onCloseKeyboard() end
    local function back() if kb then kb:onShowKeyboard() end end
    local function row(name, text)
        return { { text = text .. (self.space == name and "  \u{2713}" or ""), align = "left", callback = function()
            UIManager:close(dialog)
            self.space = name
            self.visibility = NoteEditor.visibilityAfterMove(self.visibility, name)
            self:redraw()
            back()
            if o.on_done then o.on_done(name) end
        end } }
    end
    local rows = { row(nil, _("No space")) }
    local listed = false
    for _i, sp in ipairs(self.spaces or {}) do
        rows[#rows + 1] = row(sp.name, sp.title)
        if sp.name == self.space then listed = true end
    end
    if self.space and not listed then rows[#rows + 1] = row(self.space, self:spaceLabel()) end
    dialog = ButtonDialog:new{ title = _("Space"), buttons = rows, tap_close_callback = back }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    UIManager:show(dialog)
    return dialog
end

function Editor:save(no_tags)
    -- (a voice note still recording: stopped now and kept, so it goes with the note)
    local VoiceNow = package.loaded["gzreader_voicenote"]
    if VoiceNow then pcall(VoiceNow.noteLeaving, self, true) end
    local text = self:text():gsub("%s+$", "")
    local has_photos = #(self.photos or {}) > 0 or #(self.sent or {}) > 0 -- (a note can be just photos from Immich, too)
    if text == "" and not self:hasDrawing() then
        if not has_photos then
            UIManager:show(require("ui/widget/infomessage"):new{ text = _("The note is empty."), timeout = 2 })
            return
        end
    end
    -- a note without tags: Memos' AI suggests some first, when it can (not when leaving with Back: saved as it is)
    if not no_tags and self.suggest_tags and not self.tags_asked and NoteEditor.wantsTags(text) then
        self.tags_asked = true
        return self:askTags(text)
    end
    return self:saveText(text)
end

--- Is it a note to suggest tags for: some words, and no #tag yet? Pure.
function NoteEditor.wantsTags(text)
    text = tostring(text or "")
    if (" " .. text):find("[%s%(]#[%w_%-/]") then return false end
    local words = 0
    for _w in text:gmatch("%a%a%a+") do words = words + 1 end
    return words >= 3
end

--- The note with `tags` added: on a line of their own at its end. Pure.
function NoteEditor.withTags(text, tags)
    if #tags == 0 then return text end
    local list = {}
    for _i, t in ipairs(tags) do list[#list + 1] = "#" .. t end
    return text .. "\n\n" .. table.concat(list, " ")
end

--- Suggested tags (Memos' AI, Notes.edit's suggest_tags): ticked to add, then Save; or saved as it is.
function Editor:askTags(text)
    local wait = require("ui/widget/infomessage"):new{ text = _("Asking Memos for tags…") }
    UIManager:show(wait)
    local done = false
    -- (no answer in a while: saved as it is)
    local function give_up()
        if done then return end
        done = true
        UIManager:close(wait)
        Log.info("notes: no tags suggested in time")
        self:saveText(text)
    end
    UIManager:scheduleIn(NoteEditor.TAGS_WAIT, give_up)
    self.suggest_tags(text, function(tags)
        if done then return end
        done = true
        UIManager:unschedule(give_up)
        UIManager:close(wait)
        if type(tags) ~= "table" or #tags == 0 then return self:saveText(text) end
        local chosen = {}
        for i = 1, #tags do chosen[i] = true end
        local d
        local function show()
            if d then UIManager:close(d) end
            local rows = {}
            for i, t in ipairs(tags) do
                rows[#rows + 1] = { { text = (chosen[i] and "\u{2611} #" or "\u{2610} #") .. t, align = "left", callback = function()
                    chosen[i] = not chosen[i]; show()
                end } }
            end
            local picked = {}
            for i, t in ipairs(tags) do if chosen[i] then picked[#picked + 1] = t end end
            rows[#rows + 1] = {
                { text = _("Save without"), callback = function() UIManager:close(d); self:saveText(text) end },
                { text = #picked > 0 and T(_("Save with %1"), "#" .. table.concat(picked, " #")) or _("Save"), callback = function()
                    UIManager:close(d)
                    Log.info("notes: saved with", #picked, "suggested tag(s)")
                    self:saveText(NoteEditor.withTags(text, picked))
                end },
            }
            d = ButtonDialog:new{ title = _("Add tags?\nMemos' AI suggests these."), title_align = "center", buttons = rows }
            UIManager:show(d)
            NoteEditor.tags_dialog = d
        end
        show()
    end)
end

--- A new drawing (the Notes tab's Draw) after Done: the New drawing window
--- (a title and tags, then Save), not the note's page; nothing drawn: closed.
function Editor:newDrawingDone(title, tags)
    local NewDrawing = require("gzreader_newdrawing")
    if not self:hasDrawing() and not self.drawing_note then return UIManager:close(self, "full") end
    if title and self.drawing_note then
        -- a drawing note opened on its drawing: saved when something changed (a page, its name, its tags).
        -- What Memos read from the drawing (its "Text from …" section) stays under them; a note
        -- whose name and tags are as they were keeps its text exactly.
        local now = NewDrawing.content(title, tags)
        local was_title, was_tags, read = NewDrawing.parse(self.memo and self.memo.content or "")
        local same = was_title ~= nil and now == NewDrawing.content(was_title, was_tags)
        local text = same and self.memo.content or NewDrawing.contentWith(title, tags, read or self.draw_read)
        local changes = self:drawingChanges()
        UIManager:setDirty("all", "full")
        if same and #changes == 0 and not changes.order then
            return UIManager:close(self, "full")
        end
        Log.info("notes: a drawing note saved from the drawing screen")
        return self:saveText(text)
    end
    if title then
        -- Done on the drawing screen, its name and tags given there: saved at once (no window after)
        Log.info("notes: a new drawing saved from the drawing screen,", self:drawingCount(), "page(s),", #(tags or {}), "tag(s)")
        UIManager:setDirty("all", "full")
        return self:saveText(NewDrawing.content(title, tags))
    end
    -- (what's under: the Notes tab, painted again where the drawing screen was)
    UIManager:setDirty("all", "full")
    return NewDrawing.show{
        tags = self.tags,
        on_save = function(text)
            Log.info("notes: a new drawing saved from its window,", self:drawingCount(), "page(s)")
            self:saveText(text)
        end,
        on_back = function()
            local n = 0
            for _i, p in ipairs(self.pages or {}) do if not p.removed then n = n + 1 end end
            self:openDrawing(math.max(1, n))
        end,
    }
end

--- The editor out of sight: a new drawing's (only its drawing screen and
--- the New drawing window show; the Notes tab stays under them).
function Editor:paintTo(bb, x, y)
    if self.popup_only then return end
    if self.drawing_rect then
        -- (the quick note's drawing open: its sticky note's shadow and tape; the text's window out of sight)
        local r = self.drawing_rect
        bb:paintRect(x + r.x + S(6), y + r.y + S(7), r.w, r.h, Blitbuffer.gray(NoteEditor.STICKY_SHADOW))
        local tw, th = S(90), S(20)
        bb:paintRect(x + r.x + math.floor((r.w - tw) / 2), y + r.y - math.floor(th / 2), tw, th, Blitbuffer.gray(NoteEditor.STICKY_TAPE))
        return
    end
    if self.floating and self.box and self.frame then
        -- the quick note as a sticky note: its shadow under it, then a strip of tape over its top edge
        local fw, fh = self.frame:getSize().w, self.frame:getSize().h
        local bx, by = x + self.box.x, y + self.box.y
        bb:paintRect(bx + S(5), by + S(6), fw, fh, Blitbuffer.gray(NoteEditor.STICKY_SHADOW))
        InputContainer.paintTo(self, bb, x, y)
        local tw, th = S(90), S(20)
        bb:paintRect(bx + math.floor((fw - tw) / 2), by - math.floor(th / 2), tw, th, Blitbuffer.gray(NoteEditor.STICKY_TAPE))
        return
    end
    return InputContainer.paintTo(self, bb, x, y)
end

function Editor:handleEvent(ev)
    -- (out of sight: nothing reaches it, nor what's under it)
    if self.popup_only then return ev.handler == "onGesture" or nil end
    return InputContainer.handleEvent(self, ev)
end

--- Saves the note as `text` with its drawings (Save, and the New drawing window's Save).
function Editor:saveText(text)
    -- (a voice note's transcript that isn't in the text yet: a note that is only its drawing, or one saved from the drawing screen)
    if self.voice_text then
        text = require("gzreader_voicenote").appendTranscript(text, self.voice_text):gsub("%s+$", "")
        self.voice_text = nil
    end
    self.saved = true
    -- "Saving…" on the screen at once: what follows (the note queued, the Notes tab drawn
    -- again with it) takes a moment on a Kindle, and nothing else would show meanwhile
    local box = Saving.show()
    UIManager:close(self, "full")
    if self.on_save then
        local drawings = self:drawingChanges()
        self.on_save(text, self.visibility, self.visibility ~= self.original_vis, self.space, self.space ~= self.original_space,
            (#drawings > 0 or drawings.order) and drawings or nil, #(self.photos or {}) > 0 and self.photos or nil, self:photoChanges())
    end
    Saving.dropDraft(self.draft_key)
    -- (put away once what's under it has been drawn again)
    UIManager:scheduleIn(Saving.MIN_SHOWN or 0.6, function() Saving.close(box) end)
end

--- Leaves without saving: the drawing's new pages and the draft thrown away.
function Editor:discard()
    Log.info("notes: changes discarded")
    Saving.dropDraft(self.draft_key)
    self:dropDrawing()
    UIManager:close(self, "full")
end

--- Back (from the text box or the toolbar).
--- Leaving: `ask` (✕ in the top bar) asks Save, Discard or Keep writing when
--- something changed; the Back key saves what changed as you leave.
function Editor:onCloseDialog(ask)
    if not self:changed() then
        Saving.dropDraft(self.draft_key) -- (a draft offered and not taken: let go)
        UIManager:close(self, "full")
        return true
    end
    if ask ~= true and (not self.floating and self:text():gsub("%s+$", "") ~= "" or (not self.floating and self:hasDrawing())) then
        -- the full page: what's written is saved as you leave (as the Kindle's own notebooks do);
        -- ⋮ → Discard changes leaves without it. (The quick note's window, closed by a tap
        -- outside it as often by chance, still asks.)
        Log.info("notes: left the editor with changes: saved")
        self:save(true)
        return true
    end
    local dialog
    dialog = ButtonDialog:new{ title = _("Save this note?"), buttons = {
        { { text = _("Save"), align = "left", callback = function() UIManager:close(dialog); self:save() end } },
        { { text = _("Discard"), align = "left", callback = function()
            UIManager:close(dialog); Saving.dropDraft(self.draft_key); self:dropDrawing(); UIManager:close(self, "full")
        end } },
        { { text = _("Keep writing"), align = "left", callback = function() UIManager:close(dialog) end } },
    } }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    self:keyboardAside(dialog)
    UIManager:show(dialog)
    return true
end

--- opts: memo (nil for a new note), tags ({ {tag=, count=} }), spaces
--- ({ { name, title } }: your Memos spaces, or nil), space (a new note's:
--- the one the board shows), space_title(name),
--- can_draw (drawings: touch Kindles), drawing_atts (the note's drawings
--- in Memos), open_drawing (open them, or a new page, at once),
--- immich (the plugin, when a way to Immich is set up: the Photos chip),
--- on_save(text, visibility, vis_changed, space, space_changed, drawings, photos):
--- photos = { { path, filename, type } } picked from Immich (to go with the note), or nil;
--- drawings = { { att, path, filename } (drawn or edited: waiting to be
--- sent), { att, removed = true } } or nil when they're as they were.
function NoteEditor.show(opts)
    local atts = opts.drawing_atts or (opts.drawing_att and { opts.drawing_att }) or {}
    local e = Editor:new{ memo = opts.memo, tags = opts.tags, on_save = opts.on_save, plugin = opts.plugin, suggest_tags = opts.suggest_tags,
        spaces = opts.spaces, space = opts.space, space_title = opts.space_title, can_draw = opts.can_draw,
        immich = opts.immich, photo_atts = opts.photo_atts, -- (the Photos chip; the note's photos)
        drawing_atts = atts, pictures = opts.pictures }
    -- (markup_title: a book's page marked up, gzreader_bookmarkup.lua)
    -- (Draw, Edit on drawings: the drawing screen goes up with the editor, so
    -- only it is drawn; the text page shows when Done or Cancel goes back to it)
    e.drawing_first = opts.open_drawing and e:canDraw() or nil
    if e.drawing_first and opts.markup_pages then
        e.pages, e.drawing_draft_id = opts.markup_pages, opts.draft_id
        e.draw_title = opts.draft_title
    end
    -- a new drawing: Done opens the New drawing window, the note's page never shows
    if opts.new_drawing and e.drawing_first then e.popup_only, e.covers_fullscreen = true, false end
    -- a book's page marked up: named for the book and chapter, tagged in the top bar; Done saves it (no text after)
    if opts.markup_title and e.drawing_first then
        e.popup_only, e.covers_fullscreen = true, false
        e.markup_title, e.draw_title, e.draw_tags = opts.markup_title, opts.markup_title, {}
    end
    if opts.drawing_note and opts.memo and e.drawing_first then
        e.popup_only, e.covers_fullscreen, e.drawing_note = true, false, true
        e.draw_title, e.draw_tags, e.draw_read = require("gzreader_newdrawing").parse(opts.memo.content)
    end
    require("gzreader_notespane").show(e, "full")
    if e.drawing_first then e:openDrawing() end
    return e
end

NoteEditor.Editor = Editor

--- The same editor as a window over the screen (the quick panel's Quick
--- note): the book or Home stays visible around it. Same opts as show.
function NoteEditor.showFloating(opts)
    local o = { floating = true, covers_fullscreen = false }
    for k, v in pairs(opts) do o[k] = v end
    local e = Editor:new(o)
    UIManager:show(e, function() return "ui", e:area() end)
    -- (pen Kindles: straight to its sticky note to write on; Aa there for the typing window)
    -- (not over the question about a draft kept from last time: that's answered first, in the typing window)
    if o.draw_first and e:canDraw() and not e.draft_offered then e:openDrawing() else e.draw_first = nil end
    return e
end

return NoteEditor
