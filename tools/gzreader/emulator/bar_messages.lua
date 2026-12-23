-- Messages on the bar across the top (gzreader_noticebar.lua): a notice, a wait with Hide, a wait while the Kindle is
-- held (the diagnostic log being saved, through its own menu function), how far (an upload), the question to restart,
-- a notification from the device hub (Home Assistant's: one line on the bar, a long one in the middle),
-- and, over an open book, where the book is on the server: Jumped to … and the question with Go back and Stay here,
-- through gzreader_sync.lua's own applyRemote (the server's place is a stand-in). Then which of the messages moved to
-- the bar fit on this screen's bar, and which are still said in the middle of it.
--   GZ_EMU_BOOK=<epub> GZ_EMU_MODEL=scribe|pw3 GZ_EMU_TREE=<tree>/koreader run.sh bar_messages.lua <out>
-- Checks in <out>/bm-checks.txt; what fits in <out>/bm-fits.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function NB() return require("gzreader_noticebar") end
local function IM() return require("ui/widget/infomessage") end
--- The topmost strip of the notice bar on the screen, if any.
local function strip()
    local st = UIM()._window_stack
    for i = #st, 1, -1 do
        local w = st[i].widget
        if w.name == "notice banner" and not w.closed then return w end
    end
end
--- A message in the middle of the screen saying `text` (part of it)?
local function inMiddle(text)
    for _i, win in ipairs(UIM()._window_stack) do
        local w = win.widget
        if type(w.text) == "string" and w.text:find(text, 1, true) and not w.gz_strip then return w end
    end
end
local function tap(b, x, y)
    b:handleEvent({ handler = "onGesture", args = { { ges = "tap", pos = { x = x, y = y } } } })
end
--- A tap on a strip's one key (Hide, OK), as a finger's.
local function tapKey(b)
    local x, y, w, h = b:cancelBox()
    tap(b, x + math.floor(w / 2), y + math.floor(h / 2))
end
--- A tap on the key called `label` of a strip that asks.
local function tapNamed(b, label)
    local boxes = require("gzreader_printbanner").keyBoxes(b.keys, b.dimen.w)
    for i, key in ipairs(b.keys) do
        if key.text == label then tap(b, boxes[i].x + math.floor(boxes[i].w / 2), math.floor(b.dimen.h / 2)); return true end
    end
    return false
end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    E.say("touch:", tostring(NB().on()))
    -- 1. a notice (said for 4 seconds: looked at, and its picture taken, at once)
    UIM():show(NB().message(IM(), { text = "Sleep timer: paused.", timeout = 4 }))
    local b = strip()
    E.notice = b and { done = b.done, ok = b.ok, text = b.text, middle = inMiddle("Sleep timer") ~= nil }
    UIM():forceRePaint() -- (drawn now, as the screen's own round would in a moment)
    E.shot("bm-1-notice")
end, after = 6 })
add({ fn = function(E)
    local said = E.notice
    check(E, said and said.done and said.ok and said.text == "Sleep timer: paused." and not said.middle, "a notice is on the bar, with its OK; nothing in the middle of the screen")
    check(E, not strip(), "…gone by itself after its seconds")
    -- 2. a wait, with Hide
    E.wait_bar = NB().message(IM(), { text = "Asking Claude to explain…" })
    UIM():show(E.wait_bar)
end, after = 2 })
add({ shot = "bm-2-wait" })
add({ fn = function(E)
    local b = strip()
    check(E, b == E.wait_bar and not b.done and b.button == "Hide", "a wait is on the bar with Hide, until what showed it closes it")
    tapKey(b)
    local hidden = b.closed == true
    UIM():close(b) -- (what showed it closes it too, later: nothing more happens)
    check(E, hidden and not strip(), "…Hide puts it away")
    -- 3. a wait while the Kindle is held: the diagnostic log saved, as its menu row does it
    local Log = require("gzreader_log")
    local exportTo = Log.exportTo
    Log.exportTo = function(...)
        local b2 = strip()
        E.held = b2 and { text = b2.text, no_key = b2.no_key, middle = inMiddle("Saving diagnostic log") ~= nil }
        E.shot("bm-3-held") -- (the screen as it is while the log is written)
        return exportTo(...)
    end
    local plugin = require("apps/filemanager/filemanager").instance.gzreader
    plugin:exportLog()
    Log.exportTo = exportTo
end, after = 3 })
add({ fn = function(E)
    check(E, E.held and E.held.text == "Saving diagnostic log…" and E.held.no_key == true and not E.held.middle,
        "the diagnostic log being saved says so on the bar, without a key (the Kindle is held meanwhile); not in the middle")
    local saved = inMiddle("Diagnostic log saved")
    check(E, not strip() and saved ~= nil, "…the bar goes when it's saved; where it was saved is still said in the middle (three lines)")
    if saved then UIM():close(saved) end
    -- 4. how far: an upload
    local hidden = 0
    local p = NB().progress{ title = "Uploading “Dune” to BookOrbit (1 of 2)…", subtitle = "Press any key to hide; it carries on.", progress_max = 8 * 1048576 }
    p.dismiss_callback = function() hidden = hidden + 1 end
    p:show()
    p:reportProgress(4 * 1048576)
    E.progress, E.hidden = p, function() return hidden end
end, after = 2 })
add({ shot = "bm-4-how-far" })
add({ fn = function(E)
    local b = strip()
    check(E, b == E.progress and b.button == "Hide" and b.text == "Uploading “Dune” to BookOrbit (1 of 2) \u{00B7} 50% of 8.0 MB" and b.frac == 0.5,
        "an upload says what and how far on the bar, with Hide (" .. tostring(b and b.text) .. ")")
    tapKey(b)
    check(E, b.closed and E.hidden() == 1 and not strip(), "…Hide puts it away and tells the upload, which carries on")
    -- 5. a question
    E.restarts = 0
    E.ask = NB().ask("GZreader needs to restart for this", { { text = "Restart", strong = true, callback = function() E.restarts = E.restarts + 1 end }, { text = "Later" } })
end, after = 2 })
add({ shot = "bm-5-question" })
add({ fn = function(E)
    local b = strip()
    check(E, b and b == E.ask and #b.keys == 2 and b.text == "GZreader needs to restart for this", "the question to restart is on the bar with Restart and Later")
    tapNamed(b, "Later")
    check(E, b.closed and E.restarts == 0 and not strip(), "…Later puts it away; nothing restarts")
    -- 5b. a notification from the device hub (Home Assistant's), through gzreader_hubnotices.lua's own HN.take
    local HN = require("gzreader_hubnotices")
    E.hub_plugin = { store = { hub = { server = "https://hub.example.com", id = 1 } }, saveSoon = function() end }
    E.took = HN.take(E.hub_plugin, { { id = 31, title = "Front door", message = "Someone is at the door" } })
end, after = 2 })
add({ shot = "bm-5b-hub-notification" })
add({ wait = 6 })
add({ fn = function(E)
    local b = strip()
    check(E, E.took == 1 and b and b.done and b.ok and b.text == "Front door \u{00B7} Someone is at the door" and not inMiddle("Someone is at the door"),
        "a notification from the hub that fits on a line is on the bar, as its title, a dot and its words; it stays until it's tapped away (" .. tostring(b and b.text) .. ")")
    if b then tapKey(b) end
    check(E, b and b.closed and not strip(), "…OK puts it away")
    local HN = require("gzreader_hubnotices")
    local long = "The washing machine has finished its cycle and the laundry is ready to be hung out before it rains this afternoon, "
        .. "and the dryer is free too, so the towels can go in there straight away if you would rather not hang them."
    HN.take(E.hub_plugin, { { id = 32, title = "Laundry", message = long } })
    local win = inMiddle("The washing machine has finished")
    check(E, win ~= nil and not strip() and table.concat(HN.report(E.hub_plugin), ",") == "31,32",
        "…one too long for a line is in the middle of the screen, as before; both are said to be shown at the next check-in")
    if win then UIM():close(win) end
    -- 6. over a book: where it is on the server
    os.execute("mkdir -p /mnt/us/GZreader && cp " .. (os.getenv("GZ_EMU_BOOK") or "book.epub") .. " '/mnt/us/GZreader/Bar messages.epub'")
    require("apps/reader/readerui"):showReader("/mnt/us/GZreader/Bar messages.epub")
end, after = 8 })
add({ fn = function(E)
    local ui = require("apps/reader/readerui").instance
    local plugin = ui and ui.gzreader -- (the book's own: the file browser is closed while a book is open)
    E.say("reader:", tostring(ui ~= nil), "plugin:", tostring(plugin ~= nil), "server:", plugin and plugin:serverName() or "?")
    local Sync = require("gzreader_sync")
    E.entry = {}
    local sync = Sync:new(plugin, ui, E.entry, 7)
    E.kept_sync = plugin.sync
    plugin.sync = sync
    E.sync, E.plugin = sync, plugin
    E.there = { pct = 70 }
    sync.remotePosition = function() return E.there end
    sync.localPosition = function() return { pct = 62.5 } end
    sync.isRolling = function() return false end
    sync.jumpTo = function(_s, r) E.jumped = r end
    sync.push = function(_s, force) E.pushed = force end
    plugin.serverCan = function() return false end
    sync:applyRemote({}, true)
    -- (said for 2 seconds: looked at, and its picture taken, at once)
    local b = strip()
    E.jumped_said = b and { done = b.done, text = b.text, middle = inMiddle("Jumped to") ~= nil }
    UIM():forceRePaint()
    E.shot("bm-6-jumped")
end, after = 4 })
add({ fn = function(E)
    local said = E.jumped_said
    check(E, said and said.done and said.text == "Jumped to 70% from " .. E.plugin:serverName() .. "." and E.jumped == E.there and not said.middle,
        "over a book: Jumped to … is a notice on the bar, not a message over the page (" .. tostring(said and said.text) .. ")")
    check(E, not strip(), "…gone after its 2 seconds")
    E.there = { pct = 48.2 }
    E.jumped = nil
    E.sync:applyRemote({}, true)
end, after = 2 })
add({ shot = "bm-7-earlier-position" })
add({ fn = function(E)
    local b = strip()
    local st = UIM()._window_stack
    local question_window = false
    for _i, win in ipairs(st) do if win.widget.ok_text == "Go back" then question_window = true end end
    check(E, b and b == E.sync.asked and b.text == E.plugin:serverName() .. " is at 48.2%, this Kindle at 62.5%" and b.keys[1].text == "Go back" and b.keys[2].text == "Stay here"
        and not question_window, "over a book: the server's earlier position is asked about on the bar, with Go back and Stay here; no window over the page (" .. tostring(b and b.text) .. ")")
    -- the book is still read under it: a tap on the page isn't the bar's
    local under = b and b:under()
    check(E, under ~= nil and (under.name == "ReaderUI" or under == require("apps/reader/readerui").instance), "…the book is what's under the bar (its touches go to it)")
    tapNamed(b, "Stay here")
    check(E, b.closed and E.jumped == nil and E.pushed == true and E.entry.stayed_from ~= nil,
        "…Stay here: this Kindle's place is kept and sent; that position isn't asked about again")
    E.sync:applyRemote({}, true)
    E.again = E.sync.asked
end, after = 2 })
add({ fn = function(E)
    local b = strip()
    check(E, b and b == E.again, "asked about again when asked for (Sync now)")
    tapNamed(b, "Go back")
    check(E, b.closed and E.jumped == E.there, "…Go back goes to the server's place")
    E.sync:applyRemote({}, true)
    E.left = E.sync.asked
    E.sync:closeAsked()
    check(E, E.left and E.left.closed and not strip(), "…and a question still up goes when the book is left")
    E.plugin.sync = E.kept_sync
    -- 7. which of the messages fit on this screen's bar
    local one, none, two = nil, {}, { { text = "Go back" }, { text = "Stay here" } }
    local rows = {
        { "Asking Claude to explain…", one }, { "Asking Claude for flashcards…", one }, { "Asking Claude for quiz questions…", one },
        { "Asking Claude for flashcards…\n15 of 40 so far", one },
        { "Asking Claude for a theme your books share…", one }, { "Asking Claude for a theme: the sea…", one }, { "Looking through your notes…", one },
        { "Mealie's AI is reading the recipe…\nThis can take a minute.", one }, { "Mealie's AI is reading the note…\nThis can take a minute.", one },
        { "Mealie is reading the page…", one },
        { "Continuing from 11:23:45 (Plex).", one }, { "Continuing from 11:23:45 (Grimmory).", one }, { "Headphones unplugged: audiobook paused.", one },
        { "The end of the audiobook.", one }, { "Sleep timer: paused.", one }, { "Sleep timer: paused at the end of the chapter.", one },
        { "Headphones unplugged: read aloud stopped.", one }, { "Jumped to 62.5% from BookOrbit.", one }, { "Already in sync with BookOrbit.", one },
        { "No reading progress on BookOrbit yet.", one },
        { "Making the planner…", none }, { "Sending the planner to Memos (372 pages)…", one }, { "Sending 12 photo(s)…", none },
        { "Downloading IMG_20261221_103455.jpg…", one }, { "Loading photos…", none }, { "Fetching 12 photo(s)…", none }, { "Opening Immich…", none },
        { "Fetching the stickers…", none }, { "Fetching Animals and pets stickers…", none },
        { "Downloading the dictionary (12 MB)…\nThis takes a minute or two.", none }, { "Downloading the word lists for the games (2.1 MB)…", none },
        { "Checking the calendar link…", none }, { "Looking for printers on this Wi-Fi…", one }, { "Looking for Home Assistant on this Wi-Fi…", one },
        { "Saving diagnostic log…", none }, { "Preparing the diagnostic log…", none }, { "Getting the narration ready…", none },
        { "BookOrbit is at 48.2%, this Kindle at 62.5%", two }, { "GZreader needs to restart for this", { { text = "Restart" }, { text = "Later" } } },
    }
    local out, whole, first, middle = {}, 0, 0, 0
    for _i, row in ipairs(rows) do
        local said = NB().words(row[1], row[2])
        local joined = NB().line(row[1])
        local how = said == nil and "MIDDLE" or (said == joined and "bar   " or "bar 1 ")
        if said == nil then middle = middle + 1 elseif said == joined then whole = whole + 1 else first = first + 1 end
        out[#out + 1] = how .. " " .. joined
    end
    local f = io.open(E.out .. "/bm-fits.txt", "w"); f:write(table.concat(out, "\n") .. "\n"); f:close()
    E.say("fits:", whole, "whole,", first, "by their first line,", middle, "still in the middle, of", #rows)
    check(E, whole + first + middle == #rows and whole >= 30, whole .. " of " .. #rows .. " messages fit on this screen's bar whole, " .. first
        .. " by their first line, " .. middle .. " are still said in the middle (bm-fits.txt)")
    -- a message too long for the bar is the window it was
    local long_text = "This book's chapters can't be read as text here (a PDF or a comic). Select some text and use Flashcards from the selection instead, "
        .. "or open the book's EPUB if the server has one: its chapters can be read, and cards made from them."
    local long = NB().message(IM(), { text = long_text, timeout = 4 })
    check(E, long.name ~= "notice banner" and long.text == long_text, "a message too long for the bar is the message it was")
    local fh = io.open(E.out .. "/bm-checks.txt", "w"); fh:write(table.concat(checks, "\n") .. "\n"); fh:close()
end, after = 1 })
return s
