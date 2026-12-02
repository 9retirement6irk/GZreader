-- Looking a word up with no dictionary (gzreader_dictionary.lua): a book
-- (GZ_EMU_BOOK), the dictionary taken off, a word looked up: GZreader's offer
-- (Download, Not now), not KOReader's "No dictionaries installed…". Download
-- (the network swapped for the real zip, GZ_DICT_ZIP, made by
-- tools/gzreader/make-dictionary.sh): unpacked with KOReader's own libarchive,
-- then the same word looked up with KOReader's sdcv: its definition shows.
--   GZ_EMU_BOOK=<epub> GZ_DICT_ZIP=<gzreader-dictionary.zip> GZ_EMU_TREE=<tree>/koreader run.sh dictionary_lookup.lua <out>
-- Checks go to <out>/dictionary-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function reader() return require("apps/reader/readerui").instance end
local function find(test) local st = UIM()._window_stack; for i = #st, 1, -1 do if test(st[i].widget) then return st[i].widget end end end
add({ fn = function()
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    require("gzreader_dictionary").remove()
    package.loaded["gzreader_dictionary"] = nil -- (opening a book shouldn't need it: checked below)
    require("apps/reader/readerui"):showReader(os.getenv("GZ_EMU_BOOK"))
end, after = 14 })
add({ fn = function()
    check(package.loaded["gzreader_dictionary"] == nil, "opening a book doesn't load gzreader_dictionary.lua (only a lookup with no dictionary does)")
    local Dict = require("gzreader_dictionary")
    check(not Dict.here() and not Dict.anyHere(), "no dictionary on the device")
    check(require("apps/reader/modules/readerdictionary").gz_offer_hooked == true, "GZreader's offer is hooked into the book's lookups")
    reader().dictionary:onLookupWord("cat", true)
end, after = 4 })
add({ shot = "dictionary-1-offer" })
add({ fn = function()
    local box = find(function(w) return w.ok_text == "Download" and w.cancel_text == "Not now" end)
    check(box ~= nil and tostring(box.text):find("isn't on this device", 1, true) ~= nil, "a word looked up: GZreader's offer, Download or Not now")
    check(find(function(w) return w.results ~= nil end) == nil, "…not KOReader's No dictionaries installed window")
    local Dict = require("gzreader_dictionary")
    -- (the network: the real zip, as if it came from the updates branch)
    Dict.download = function() return Dict.install(os.getenv("GZ_DICT_ZIP"), "emulator") end
    require("ui/network/manager").runWhenOnline = function(_self, fn) fn() end
    if box then UIM():close(box); box.ok_callback() end
end, after = 10 })
add({ shot = "dictionary-2-definition" })
add({ fn = function(E)
    local Dict = require("gzreader_dictionary")
    check(Dict.here() and Dict.version() == "emulator", "Download: unpacked into data/dict/oewn with KOReader's libarchive")
    local w = find(function(x) return x.results ~= nil and x.word ~= nil end)
    local defs = {}
    for _i, r in ipairs(w and w.results or {}) do defs[#defs + 1] = tostring(r.dict) .. ": " .. tostring(r.definition):sub(1, 80) end
    check(w ~= nil and w.word == "cat" and table.concat(defs, "\n"):find("Open English WordNet", 1, true) ~= nil
        and table.concat(defs, "\n"):lower():find("feline", 1, true) ~= nil,
        "…and the same word looked up at once, with its definition from the dictionary: " .. (defs[1] or "none"))
    local f = io.open(E.out .. "/dictionary-checks.txt", "w")
    f:write(table.concat(lines, "\n"), "\n")
    f:close()
end, after = 2 })
return s
