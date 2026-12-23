--[[--
The Recipes tab: your Mealie recipes, to read from the Kindle (ZenOS's tab
bar; off until turned on in Settings → Accounts and services → Recipes →
Recipes tab, or Settings → Home and tabs → Tab bar → Tabs).

  Refresh                               340 recipes · 2 min ago
  Search                                                 ›
  Category                              All              ›
  Order                                 A to Z           ›
  New recipe                                             ›
  Apple pie                             1 hour 20 minutes ›
  Banana bread                          1 hour           ›
  …
  More recipes                          50 of 340        ›

A recipe opens as a page of text: what it makes and how long it takes, the
ingredients, the numbered steps, the notes. In the Bookshelf view it's a
page of the cookbook binder (gzreader_recipepage.lua) or an index card
(gzreader_recipecard.lua), as the look chosen.

The list shown at once is the last one kept on the Kindle; it's fetched
again when the tab opens (when Wi-Fi is on, or may be turned on by itself)
and with Refresh. A recipe you've opened is kept too, so it opens at once
the next time and can be read with Wi-Fi off; it's fetched again quietly when
Wi-Fi is on. The Kindles without Wi-Fi (2, DX) can't reach Mealie: the tab
says so, and Settings doesn't offer it.

In the Bookshelf view the same rows are drawn in one of two looks (Settings
→ Accounts and services → Recipes → Look): a family cookbook, a ring binder
open at its contents with the categories as divider tabs
(gzreader_recipebinder.lua; a recipe opens as a page of it,
gzreader_recipepage.lua, with Cook along, gzreader_cookalong.lua), or a
recipe box, the categories as its dividers' tabs and the recipes as the
cards filed in it (gzreader_recipebox.lua; a recipe opens as an index card).
The other views keep this list.

gzreader_mealie.lua talks to Mealie.
]]

local InfoMessage = require("ui/widget/infomessage")
local Menu = require("ui/widget/menu")
local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local function M() return require("gzreader_mealie") end
local function Async() return require("gzreader_async") end
local function Net() return require("gzreader_net") end

local Recipes = {
    TAB_ID = "ct_recipes",
}
Recipes.__index = Recipes

local here = (debug.getinfo(1, "S").source or ""):match("^@(.*)/[^/]+$") or "plugins/gzreader.koplugin"
Recipes.ICON = here .. "/icons/recipes/recipe.svg"

local function info(text, timeout)
    UIManager:show(InfoMessage:new{ text = text, timeout = timeout })
end

local function confirm(text, ok_text, fn, cancel_fn, cancel_text)
    UIManager:show(require("ui/widget/confirmbox"):new{ text = text, ok_text = ok_text, ok_callback = fn,
        cancel_callback = cancel_fn, cancel_text = cancel_text })
end

local function store(plugin)
    plugin.store.mealie = plugin.store.mealie or {}
    return plugin.store.mealie
end

function Recipes.client(plugin) return M():new(store(plugin)) end

--- No Wi-Fi to reach Mealie with: a Kindle 2 or DX, or syncing through a
--- computer chosen in Settings.
function Recipes.noWifi()
    if Net().usb then return true end
    local ok, Usb = pcall(require, "gzreader_usbsync")
    return ok and Usb.noWifi() or false
end

---------------------------------------------------------------- the tab bar

--- Whether the Recipes tab is in the tab bar.
function Recipes.tabShown() return require("gzreader_tabs").shown(Recipes.TAB_ID) end

--- Put the Recipes tab in the tab bar, or take it out (as Settings → Home
--- and tabs → Tab bar → Tabs does). False when it can't (no ZenOS, or 7
--- tabs already).
function Recipes.setTabShown(on)
    return require("gzreader_tabs").setShown(Recipes.TAB_ID, on, Recipes.tabEntry(), info)
end

--- The tab's entry in ZenOS's tab list (config/defaults.lua has the same).
function Recipes.tabEntry()
    return { id = Recipes.TAB_ID, type = "action", action = { gzreader_recipes = true }, label = "Recipes", icon = "tab_recipes" }
end

---------------------------------------------------------------- the list

function Recipes.new(plugin)
    return setmetatable({ plugin = plugin, filter = {} }, Recipes)
end

local function ago(at)
    if not at then return nil end
    local m = math.floor((os.time() - at) / 60)
    if m < 1 then return _("just now") end
    if m < 60 then return T(_("%1 min ago"), m) end
    if m < 24 * 60 then return os.date("%H:%M", at) end
    return os.date("%d %b", at)
end

--- Whether the list is narrowed (a search or a category).
function Recipes:filtered()
    return self.filter.search ~= nil or self.filter.category ~= nil
end

--- What the Refresh row says.
function Recipes:updatedText()
    if self.fetching then return _("updating…") end
    if self.err and not self.list then return _("couldn't update") end
    local list = self.list
    if not list then return "" end
    local n = list.total or #list.items
    local count = n == 1 and _("1 recipe") or T(_("%1 recipes"), n)
    local when = ago(list.at)
    return when and (count .. " · " .. when) or count
end

--- The list: Refresh, Search, Category and Order, then the recipes, and
--- More recipes while Mealie has more.
function Recipes:rootItems()
    local plugin = self.plugin
    local Rows = require("gzreader_rows")
    if Recipes.noWifi() then
        return Rows.mark({ Rows.about(_("No Wi-Fi here"),
            _("Mealie is reached over Wi-Fi, and this Kindle syncs through a computer (it has no Wi-Fi, or Sync through a computer is chosen in Settings → General → Transfer).")) })
    end
    if not Recipes.client(plugin):isConnected() then
        return Recipes.connectItems(plugin, function() self:reload() end)
    end
    local f = self.filter
    local items = {
        { text = _("Refresh"), gz_icon = Rows.FILE.sync, mandatory = self:updatedText(), gz_no_arrow = true,
          gz_recipes = "refresh", keep_menu_open = true, callback = function() self:refresh(true) end },
        { text = _("Search"), gz_icon = "search", mandatory = f.search, gz_recipes = "search", keep_menu_open = true, callback = function() self:askSearch() end },
        { text = _("Category"), gz_icon = "label", mandatory = f.category and f.category.name or _("All"), gz_recipes = "category", keep_menu_open = true,
          callback = function() self:askCategory() end },
        { text = _("Order"), gz_icon = "sort", mandatory = f.newest and _("Newest first") or _("A to Z"), gz_recipes = "order", keep_menu_open = true,
          callback = function() self:setFilter({ newest = not f.newest }) end },
        { text = _("New recipe"), gz_icon = "add", gz_recipes = "new", keep_menu_open = true, callback = function() self:newRecipe() end },
    }
    local list = self.list
    if not list then
        items[#items + 1] = { text = self.err and M().why(self.err) or _("Loading…"), select_enabled = false, dim = true }
        return Rows.mark(items)
    end
    for _i, r in ipairs(list.items) do
        items[#items + 1] = { text = r.name, mandatory = r.time, gz_icon = Recipes.ICON, gz_recipe = r.slug, keep_menu_open = true,
            callback = function() self:open(r) end }
    end
    if #list.items == 0 then
        items[#items + 1] = { text = self:filtered() and _("No recipes found. Change the search or the category.") or _("No recipes in Mealie yet."),
            select_enabled = false, dim = true }
    end
    if (list.page or 1) < (list.pages or 1) then
        items[#items + 1] = { text = _("More recipes"), gz_icon = "download", gz_more = true, keep_menu_open = true,
            mandatory = self.fetching_more and _("loading…") or T(_("%1 of %2"), #list.items, list.total or "?"),
            callback = function() self:more() end }
    end
    if self.err then
        items[#items + 1] = { text = M().why(self.err), select_enabled = false, dim = true }
    end
    return Rows.mark(items)
end

--- Draw the list again. `keep_page`: on the page it's on (a refresh, More
--- recipes); otherwise from the top.
function Recipes:redraw(keep_page)
    if self.closed or not self.menu then return end
    self.menu:switchItemTable(nil, self:rootItems(), keep_page and -1 or nil)
end

--- After connecting or disconnecting: the list from the start.
function Recipes:reload()
    if self.closed or not self.menu then return end
    self.filter, self.err = {}, nil
    self.list = Recipes.client(self.plugin):isConnected() and M().loadList() or nil
    self.cats = self.list and self.list.cats or nil
    self:redraw()
    if Recipes.client(self.plugin):isConnected() and not Recipes.noWifi() then self:refresh(true) end
end

--- Change the search, category or order (`changes`: the fields to set;
--- `false` clears one) and fetch the list again.
function Recipes:setFilter(changes)
    for k, v in pairs(changes) do self.filter[k] = v or nil end
    self.list, self.err = nil, nil
    -- (the whole list, by name: the one kept on the Kindle, shown meanwhile)
    if not self:filtered() and not self.filter.newest then self.list = M().loadList() end
    self:redraw()
    self:refresh(true)
end

--- Fetch the list's first page. `asked`: you asked for it (Wi-Fi may be
--- turned on); otherwise only when Wi-Fi is on already (or may be, by its
--- mode).
function Recipes:refresh(asked)
    if self.fetching or self.closed then return end
    local plugin = self.plugin
    local client = Recipes.client(plugin)
    if not client:isConnected() or Recipes.noWifi() then return end
    local f = self.filter
    local opts = { search = f.search, category = f.category and f.category.id, newest = f.newest }
    local plain = not self:filtered() and not f.newest
    Net().run(function()
        if self.fetching or self.closed then return end
        self.fetching = true
        if asked then self:redraw(true) end
        Async().run(nil, function()
            local list, err = client:recipes(1, opts)
            -- (the categories with it: the recipe box's dividers; the list does without them)
            if list then list.cats = client:categories() end
            return list, err
        end, function(list, err)
            self.fetching = false
            if self.closed then return end
            -- (the search or category changed meanwhile: that one's answer is on its way)
            if f ~= self.filter or opts.search ~= self.filter.search or opts.newest ~= self.filter.newest
                    or opts.category ~= (self.filter.category and self.filter.category.id) then
                return self:refresh(true)
            end
            if list then
                list.at = os.time()
                self.cats = list.cats or self.cats
                list.cats = self.cats
                self.list, self.err = list, nil
                if plain then M().saveList(list) end
                Log.info("recipes: list fetched,", #list.items, "of", tostring(list.total), self:filtered() and "(narrowed)" or "")
            else
                self.err = err
                Log.warn("recipes: couldn't update:", tostring(err))
            end
            self:redraw(true)
        end, "recipes")
    end, { reason = "Mealie", quiet = not asked })
end

--- More recipes: the next page, added to the list.
function Recipes:more()
    local list = self.list
    if self.fetching or self.fetching_more or self.closed or not list or (list.page or 1) >= (list.pages or 1) then return end
    local client = Recipes.client(self.plugin)
    local f = self.filter
    local opts = { search = f.search, category = f.category and f.category.id, newest = f.newest }
    local next_page = (list.page or 1) + 1
    Net().run(function()
        if self.fetching_more or self.closed then return end
        self.fetching_more = true
        self:redraw(true)
        Async().run(nil, function() return client:recipes(next_page, opts) end, function(more, err)
            self.fetching_more = false
            if self.closed or self.list ~= list then return end
            if more then
                local seen = {}
                for _i, r in ipairs(list.items) do seen[r.slug] = true end
                for _i, r in ipairs(more.items) do
                    if not seen[r.slug] then list.items[#list.items + 1] = r end
                end
                list.page, list.pages, list.total = next_page, more.pages, more.total
                self.err = nil
            else
                self.err = err
                Log.warn("recipes: couldn't fetch more:", tostring(err))
            end
            self:redraw(true)
        end, "recipes more")
    end, { reason = "Mealie" })
end

--- Search: words to look for (in names, descriptions and ingredients, as
--- Mealie's own search does); empty shows every recipe again.
function Recipes:askSearch()
    local InputDialog = require("ui/widget/inputdialog")
    local d
    local function go(q)
        UIManager:close(d)
        q = tostring(q or ""):gsub("^%s+", ""):gsub("%s+$", "")
        self:setFilter({ search = q ~= "" and q or false })
    end
    d = InputDialog:new{
        title = _("Search recipes"),
        input = self.filter.search or "",
        input_hint = _("A name or an ingredient"),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
            { text = _("All recipes"), callback = function() go("") end },
            { text = _("Search"), is_enter_default = true, callback = function() go(d:getInputText()) end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
    return d
end

--- Category: Mealie's categories to choose one from (or All).
function Recipes:askCategory()
    local client = Recipes.client(self.plugin)
    Net().run(function()
        Async().run(nil, function() return client:categories() end, function(cats, err)
            if self.closed then return end
            if not cats then return info(M().why(err)) end
            if #cats == 0 then return info(_("Mealie has no categories yet. Add some to your recipes there."), 4) end
            local ButtonDialog = require("ui/widget/buttondialog")
            local d
            local cur = self.filter.category and self.filter.category.id
            local buttons = { { { text = (cur == nil and "● " or "") .. _("All"), callback = function()
                UIManager:close(d)
                self:setFilter({ category = false })
            end } } }
            for _i, c in ipairs(cats) do
                buttons[#buttons + 1] = { { text = (cur == c.id and "● " or "") .. c.name, callback = function()
                    UIManager:close(d)
                    self:setFilter({ category = c })
                end } }
            end
            buttons[#buttons + 1] = { { text = _("Cancel"), callback = function() UIManager:close(d) end } }
            d = ButtonDialog:new{ title = _("Category"), title_align = "center", buttons = buttons }
            UIManager:show(d)
        end, "recipes categories")
    end, { reason = "Mealie" })
end

---------------------------------------------------------------- a new recipe

--- New recipe: write it here, draw it (a touch screen), import it from a
--- note in Memos (Mealie's AI reads it), or have Mealie read it from a web
--- page. A drawn recipe not sent yet comes first.
function Recipes:newRecipe()
    local ButtonDialog = require("ui/widget/buttondialog")
    local d
    local buttons = {}
    local waiting = Recipes.drawnPages()
    if #waiting > 0 then
        buttons[#buttons + 1] = { { text = _("Send the drawn recipe to Mealie"), callback = function() UIManager:close(d); self:sendDrawing(waiting) end } }
    end
    buttons[#buttons + 1] = { { text = _("Write it here"), callback = function() UIManager:close(d); self:writeRecipe() end } }
    if Recipes.canDraw() then
        buttons[#buttons + 1] = { { text = _("Draw it"), callback = function() UIManager:close(d); self:drawRecipe() end } }
    end
    if Recipes.canImport(self.plugin) then
        buttons[#buttons + 1] = { { text = _("Import it"), callback = function() UIManager:close(d); self:importNote() end } }
    end
    buttons[#buttons + 1] = { { text = _("From a web address"), callback = function() UIManager:close(d); self:importRecipe() end } }
    buttons[#buttons + 1] = { { text = _("Cancel"), callback = function() UIManager:close(d) end } }
    d = ButtonDialog:new{ title = _("New recipe"), title_align = "center", buttons = buttons }
    UIManager:show(d)
    return d
end

---------------------------------------------------------------- a drawn recipe
-- (the owner, 2026-11-30: "an option to create recipes in mealie with
-- drawing… a recipe paper template… uploaded to mealie and use the import
-- with ai feature. And attach the drawing to the recipe")

--- Drawing needs a touch screen.
function Recipes.canDraw()
    local Device = require("device")
    return Device.isTouchDevice and Device:isTouchDevice() or false
end

--- Where a drawn recipe waits until Mealie has it.
function Recipes.drawnDir() return M().cacheDir() .. "/drawn" end

Recipes.DRAWN_KEY = "gzreader_recipe_drawn"

--- The pages of a drawn recipe not sent yet: { { path, filename } } (the files that are there).
function Recipes.drawnPages()
    local out = {}
    local lfs = require("libs/libkoreader-lfs")
    for _i, path in ipairs(G_reader_settings:readSetting(Recipes.DRAWN_KEY) or {}) do
        if type(path) == "string" and lfs.attributes(path, "mode") == "file" then
            out[#out + 1] = { path = path, filename = path:match("[^/]+$") }
        end
    end
    return out
end

--- Keep `pages` as the drawn recipe waiting (moved into drawnDir); nil: none waiting
--- (its files deleted). Returns the pages as kept.
function Recipes.keepDrawn(pages)
    local lfs = require("libs/libkoreader-lfs")
    local dir = Recipes.drawnDir()
    local kept, paths = {}, {}
    if pages then
        lfs.mkdir(M().cacheDir())
        lfs.mkdir(dir)
        for i, p in ipairs(pages) do
            local path = p.path
            if path and path:sub(1, #dir + 1) ~= dir .. "/" then
                local to = dir .. "/" .. os.time() .. "-" .. i .. ".png"
                if os.rename(path, to) then path = to end
            end
            if path then
                kept[#kept + 1] = { path = path, filename = path:match("[^/]+$") }
                paths[#paths + 1] = path
            end
        end
    end
    -- (files from before that aren't part of it any more: gone)
    local now = {}
    for _i, path in ipairs(paths) do now[path] = true end
    for _i, path in ipairs(G_reader_settings:readSetting(Recipes.DRAWN_KEY) or {}) do
        if not now[path] then os.remove(path) end
    end
    if #paths > 0 then G_reader_settings:saveSetting(Recipes.DRAWN_KEY, paths)
    else G_reader_settings:delSetting(Recipes.DRAWN_KEY) end
    return kept
end

--- The Notes tab's Recipe template (gzreader_plannerpages' "recipe", in
--- the Paper window's Planners → Health and self-care), as a page of the
--- drawing screen: the template made as a PDF, its page drawn as the
--- background, as writing on a PDF in Notes does (gzreader_pdfmarkup).
--- Returns the page, or nil, why.
function Recipes.recipePage()
    local Planner = require("gzreader_planner")
    local PdfMarkup = require("gzreader_pdfmarkup")
    local doc, why = Planner.make("recipe")
    if not doc then return nil, why end
    local lfs = require("libs/libkoreader-lfs")
    local dir = M().cacheDir()
    lfs.mkdir(dir)
    local pdf = dir .. "/recipe-template.pdf"
    local ok, err = doc:write(pdf)
    if not ok then return nil, err end
    local h, oerr = PdfMarkup.open(pdf)
    if not h then os.remove(pdf); return nil, oerr end
    local scene, perr = PdfMarkup.page(h, 1, dir)
    h.close()
    os.remove(pdf)
    if not scene then return nil, perr end
    return { scene = scene }
end

--- Draw it: the Notes tab's Recipe template (Recipes.recipePage) in the
--- drawing screen; Done sends it. First a look at whether Mealie's AI is
--- set up (when it says it isn't, nothing's drawn for nothing). `pages`:
--- a drawn recipe to change (its pages).
function Recipes:drawRecipe(pages)
    local function draw()
        local list = pages
        if not list or #list == 0 then
            local page, why = Recipes.recipePage()
            if not page then
                Log.warn("recipes: the Recipe template couldn't be made:", tostring(why))
                return info(_("Couldn't make the recipe page."), 4)
            end
            list = { page }
        end
        return require("gzreader_drawscreen").show{
            plugin = self.plugin,
            pages = list,
            title = _("New recipe"),
            on_done = function(res)
                local drawn = {}
                for _i, p in ipairs(res) do
                    if p.path and not p.removed then drawn[#drawn + 1] = { path = p.path, filename = p.filename } end
                end
                if #drawn == 0 then return Recipes.keepDrawn(nil) end
                self:sendDrawing(Recipes.keepDrawn(drawn))
            end,
        }
    end
    if pages then return draw() end
    self:withAi(draw, "no drawing")
end

--- `fn` once Mealie says its AI is set up (or doesn't say: tried all the
--- same); when it says it isn't, that's shown instead (`what`: for the log).
function Recipes:withAi(fn, what)
    local client = Recipes.client(self.plugin)
    Net().run(function()
        Async().run(nil, function() return client:aiEnabled() end, function(on, err)
            if on == false then
                Log.info("recipes: Mealie's AI isn't set up:", what)
                return info(M().why("ai_off"), 8)
            end
            if err then Log.info("recipes: couldn't ask whether Mealie's AI is set up:", tostring(err)) end
            fn()
        end, "recipes ai")
    end, { reason = "Mealie" })
end

--- Send a drawn recipe (its pages) to Mealie: its AI makes the recipe of
--- them, then each page is attached to it. Not sent: kept, to try again,
--- change, or send later from New recipe.
function Recipes:sendDrawing(pages)
    local client = Recipes.client(self.plugin)
    local paths = {}
    for _i, p in ipairs(pages) do paths[#paths + 1] = p.path end
    Net().run(function()
        local msg = require("gzreader_noticebar").message(InfoMessage, { text = _("Mealie's AI is reading the recipe…\nThis can take a minute.") })
        UIManager:show(msg)
        Async().run(nil, function()
            local slug, err, said = client:createFromDrawing(paths)
            if not slug then return nil, err, said end
            local attached = 0
            for i, path in ipairs(paths) do
                local name = #paths > 1 and T(_("Drawing %1"), i) or _("Drawing")
                if client:attachDrawing(slug, path, name) then attached = attached + 1 end
            end
            return slug, attached
        end, function(slug, a, said)
            UIManager:close(msg)
            if not slug then
                Log.warn("recipes: a drawn recipe couldn't be added:", tostring(a))
                local why = M().why(a)
                if a == "ai_failed" and said then why = why .. "\n\n" .. T(_("Mealie said: %1"), said) end
                local ButtonDialog = require("ui/widget/buttondialog")
                local d
                d = ButtonDialog:new{ title = why .. "\n\n" .. _("The drawing is kept."), title_align = "center", buttons = {
                    { { text = _("Try again"), callback = function() UIManager:close(d); self:sendDrawing(pages) end } },
                    { { text = _("Change the drawing"), callback = function() UIManager:close(d); self:drawRecipe(pages) end } },
                    { { text = _("Later (New recipe sends it)"), callback = function() UIManager:close(d) end } },
                    { { text = _("Throw it away"), callback = function()
                        UIManager:close(d)
                        confirm(_("Throw away the drawn recipe?"), _("Throw away"), function() Recipes.keepDrawn(nil) end)
                    end } },
                } }
                UIManager:show(d)
                return
            end
            Log.info("recipes: a drawn recipe added,", a, "of", #paths, "pages attached")
            Recipes.keepDrawn(nil)
            self:created(slug, a < #paths and _("Mealie made the recipe, but the drawing couldn't be attached to it.") or nil)
        end, "recipe drawn", { timeout = 330 })
    end, { reason = "Mealie" })
end

---------------------------------------------------------------- a note imported
-- (the owner, 2026-11-30: "add an import it option where you can select a
-- memo from notes to import using mealie ai, it should be able to import
-- text, drawings, or a marked up pdf")
--
-- A note from the Notes tab (Memos), as Mealie's Import with AI takes it:
-- its text as `content`, its drawings and pictures as `images` (a marked-up
-- PDF's pages are drawings: the page with the ink on it), its PDFs (and
-- other documents Mealie reads) as `documents`. The new recipe gets the
-- note's drawings and PDFs as its files, as Draw it does.

Recipes.NOTE_IMAGES = 10 -- pictures sent at most (drawings first)
Recipes.NOTE_DOCUMENTS = 3
Recipes.IMAGE_TYPES = { ["image/png"] = true, ["image/jpeg"] = true, ["image/jpg"] = true, ["image/webp"] = true, ["image/gif"] = true }
Recipes.DOCUMENT_TYPES = { pdf = "application/pdf", docx = "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    odt = "application/vnd.oasis.opendocument.text", md = "text/markdown", txt = "text/plain", rtf = "application/rtf",
    html = "text/html", htm = "text/html" }

--- Import it needs Memos signed in (the Notes tab's notes).
function Recipes.canImport(plugin)
    local s = plugin and plugin.store and plugin.store.memos
    return type(s) == "table" and s.server ~= nil and s.token ~= nil
end

local function isDrawing(a) return require("gzreader_drawing").isDrawingName(a.filename) end

--- A note's text as the AI is sent it: its pictures' lines left out (the
--- pictures go as pictures), trimmed; nil when there's none.
function Recipes.noteText(content)
    local out = {}
    for line in (tostring(content or "") .. "\n"):gmatch("(.-)\n") do
        local bare = line:gsub("!%[[^%]]*%]%([^%)]*%)", "")
        if bare:match("%S") or not line:match("%S") then out[#out + 1] = bare end
    end
    local text = table.concat(out, "\n"):gsub("^%s+", ""):gsub("%s+$", "")
    return text ~= "" and text or nil
end

--- What of note `m` goes to Mealie: { content, images, documents } (the
--- attachments, drawings before pictures; links left out), or nil when
--- there's nothing to read.
function Recipes.noteSources(m)
    local drawings, photos, docs = {}, {}, {}
    for _i, a in ipairs(type(m) == "table" and m.attachments or {}) do
        local t = tostring(a.type or ""):lower()
        local ext = tostring(a.filename or ""):lower():match("%.(%w+)$")
        if a.name and not a.link then -- (a link: nothing on Memos to fetch)
            if Recipes.IMAGE_TYPES[t] or (t == "" and (ext == "png" or ext == "jpg" or ext == "jpeg")) then
                if isDrawing(a) then drawings[#drawings + 1] = a else photos[#photos + 1] = a end
            elseif ext and Recipes.DOCUMENT_TYPES[ext] and #docs < Recipes.NOTE_DOCUMENTS then
                docs[#docs + 1] = a
            end
        end
    end
    local images = {}
    for _i, list in ipairs({ drawings, photos }) do
        for _j, a in ipairs(list) do if #images < Recipes.NOTE_IMAGES then images[#images + 1] = a end end
    end
    local src = { content = Recipes.noteText(m and m.content), images = images, documents = docs }
    if not src.content and #images == 0 and #docs == 0 then return nil end
    return src
end

--- A note's row in the list: its first line (else its first file's name),
--- and what it holds ("Text · 2 drawings · PDF").
function Recipes.noteRow(m)
    local src = Recipes.noteSources(m)
    if not src then return nil end
    local first = require("gzreader_sticky").preview(m.content or ""):match("[^\n]+")
    local title = first and first:gsub("^%s+", "") or nil
    if not title or title == "" then
        local a = src.images[1] or src.documents[1]
        title = a and tostring(a.filename) or _("Note")
    end
    if #title > 80 then title = title:sub(1, 77):gsub("[\128-\191]*$", ""):gsub("[\192-\255]$", "") .. "…" end
    local drawn, pics = 0, 0
    for _i, a in ipairs(src.images) do if isDrawing(a) then drawn = drawn + 1 else pics = pics + 1 end end
    local has = {}
    if src.content then has[#has + 1] = _("Text") end
    if drawn > 0 then has[#has + 1] = drawn == 1 and _("Drawing") or T(_("%1 drawings"), drawn) end
    if pics > 0 then has[#has + 1] = pics == 1 and _("Picture") or T(_("%1 pictures"), pics) end
    for _i, a in ipairs(src.documents) do has[#has + 1] = (tostring(a.filename):match("%.(%w+)$") or _("File")):upper() end
    return { text = title, mandatory = table.concat(has, " · "), gz_memo = m }
end

--- The notes kept on the Kindle (the Notes tab's copy), newest first, as rows;
--- archived ones and notes with nothing to read left out.
function Recipes.noteRows()
    local lock = package.loaded.gzreader_lock
    if lock and lock.private() then return {} end
    local cache = require("gzreader_memos").loadCache()
    local notes = {}
    for _i, m in ipairs(cache and cache.notes or {}) do
        if type(m) == "table" and not m.archived then notes[#notes + 1] = m end
    end
    table.sort(notes, function(a, b) return tostring(a.updated or a.created or "") > tostring(b.updated or b.created or "") end)
    local rows = {}
    for _i, m in ipairs(notes) do rows[#rows + 1] = Recipes.noteRow(m) end
    return rows
end

--- Import it: once Mealie says its AI is set up, the notes to choose from.
function Recipes:importNote()
    self:withAi(function() self:chooseNote() end, "no import")
end

function Recipes:chooseNote()
    local rows = Recipes.noteRows()
    if #rows == 0 then
        return info(_("No notes on this Kindle yet. Open the Notes tab once to fetch them from Memos."), 5)
    end
    local menu
    menu = Menu:new{
        title = _("Import a note"), subtitle = _("Mealie's AI makes a recipe of it"),
        item_table = rows, covers_fullscreen = true, is_borderless = true, is_popout = false,
        onMenuSelect = function(_m, item)
            UIManager:close(menu)
            self:sendNote(item.gz_memo)
        end,
        close_callback = function() UIManager:close(menu) end,
    }
    UIManager:show(menu)
    self.note_menu = menu
    return menu
end

--- Send note `m` to Mealie's AI: the note as Memos has it now (else as kept),
--- its files fetched (or the copies the Notes tab keeps), then the recipe
--- made and its drawings and PDFs attached to it.
function Recipes:sendNote(m)
    local client = Recipes.client(self.plugin)
    local memos_store = self.plugin.store.memos
    Net().run(function()
        local msg = require("gzreader_noticebar").message(InfoMessage, { text = _("Mealie's AI is reading the note…\nThis can take a minute.") })
        UIManager:show(msg)
        Async().run(nil, function()
            local Memos = require("gzreader_memos")
            local memos = Memos:new(memos_store)
            local fresh = memos:get(m.name)
            local note = fresh and Memos.slim(fresh) or m
            local src = Recipes.noteSources(note)
            if not src then return nil, "nothing_to_read" end
            local lfs = require("libs/libkoreader-lfs")
            local function local_copy(a)
                local path = Memos.filePath(a)
                if lfs.attributes(path, "mode") ~= "file" and not memos:download(a, path) then return nil end
                return path
            end
            local images, documents = {}, {}
            for _i, a in ipairs(src.images) do
                local path = local_copy(a)
                if not path then return nil, "no_file" end
                images[#images + 1] = { path = path, filename = a.filename, type = a.type ~= "" and a.type or nil, drawing = isDrawing(a) }
            end
            for _i, a in ipairs(src.documents) do
                local path = local_copy(a)
                if not path then return nil, "no_file" end
                local ext = tostring(a.filename):lower():match("%.(%w+)$")
                documents[#documents + 1] = { path = path, filename = a.filename, type = Recipes.DOCUMENT_TYPES[ext], ext = ext }
            end
            local slug, err, said = client:createWithAi({ content = src.content, images = images, documents = documents })
            if not slug then return nil, err, said end
            -- its drawings and PDFs go with the recipe
            local wanted, attached, drawings = 0, 0, 0
            for _i, f in ipairs(images) do if f.drawing then drawings = drawings + 1 end end
            local n = 0
            for _i, f in ipairs(images) do
                if f.drawing then
                    n = n + 1
                    wanted = wanted + 1
                    if client:attachDrawing(slug, f.path, drawings > 1 and T(_("Drawing %1"), n) or _("Drawing")) then attached = attached + 1 end
                end
            end
            for _i, f in ipairs(documents) do
                if f.ext == "pdf" then
                    wanted = wanted + 1
                    local name = tostring(f.filename):gsub("%.[^.]+$", "")
                    if client:attachFile(slug, f.path, name ~= "" and name or "PDF", "pdf", "mdi-file-pdf-box", "application/pdf") then attached = attached + 1 end
                end
            end
            return slug, { attached = attached, wanted = wanted, text = src.content ~= nil, images = #images, documents = #documents }
        end, function(slug, r, said)
            UIManager:close(msg)
            if not slug then
                Log.warn("recipes: a note couldn't be imported:", tostring(r))
                local why = M().why(r == "ai_failed" and "ai_failed_note" or r)
                if r == "ai_failed" and said then why = why .. "\n\n" .. T(_("Mealie said: %1"), said) end
                local ButtonDialog = require("ui/widget/buttondialog")
                local d
                d = ButtonDialog:new{ title = why, title_align = "center", buttons = {
                    { { text = _("Try again"), callback = function() UIManager:close(d); self:sendNote(m) end } },
                    { { text = _("Choose another note"), callback = function() UIManager:close(d); self:chooseNote() end } },
                    { { text = _("Cancel"), callback = function() UIManager:close(d) end } },
                } }
                UIManager:show(d)
                return
            end
            Log.info("recipes: a recipe imported from a note:", r.text and "text," or "no text,", r.images, "pictures,", r.documents,
                "documents;", r.attached, "of", r.wanted, "files attached")
            self:created(slug, r.attached < r.wanted and _("Mealie made the recipe, but the note's drawings or PDF couldn't be attached to it.") or nil)
        end, "recipe from note", { timeout = 600 })
    end, { reason = "Mealie" })
end

--- The three things to type, in order: { key, title, hint, lines }.
Recipes.DRAFT_STEPS = {
    { key = "name", title = _("New recipe · 1 of 3: its name"), hint = _("Apple pie") },
    { key = "ingredients", title = _("New recipe · 2 of 3: the ingredients, one a line"), lines = true,
      hint = _("2 cups flour\n1 cup butter, cold\n\nA line ending in a colon starts a section:\nFilling:\n6 apples") },
    { key = "steps", title = _("New recipe · 3 of 3: the steps, one a line"), lines = true,
      hint = _("Rub the butter into the flour.\nRoll out and line the dish.") },
}

--- Write it here: its name, then its ingredients, then its steps, each in
--- a box of its own (Back keeps what was typed), then Save sends it to
--- Mealie. A category chosen in the tab becomes the new recipe's.
--- `draft`, `at`: where to go on (tests; Back and Next).
function Recipes:writeRecipe(draft, at)
    draft = draft or {}
    at = at or 1
    local step = Recipes.DRAFT_STEPS[at]
    local InputDialog = require("ui/widget/inputdialog")
    local d
    local function keep() draft[step.key] = d:getInputText() end
    local row = { { text = _("Cancel"), id = "close", callback = function()
        keep()
        UIManager:close(d)
        local typed = (draft.name or "") .. (draft.ingredients or "") .. (draft.steps or "")
        if typed:match("%S") then
            confirm(_("Throw away this new recipe?"), _("Throw away"), function() end, function() self:writeRecipe(draft, at) end)
        end
    end } }
    if at > 1 then
        row[#row + 1] = { text = _("Back"), callback = function() keep(); UIManager:close(d); self:writeRecipe(draft, at - 1) end }
    end
    if at < #Recipes.DRAFT_STEPS then
        row[#row + 1] = { text = _("Next"), is_enter_default = not step.lines, callback = function()
            keep()
            if step.key == "name" and not tostring(draft.name or ""):match("%S") then return info(M().why("no_name"), 3) end
            UIManager:close(d)
            self:writeRecipe(draft, at + 1)
        end }
    else
        row[#row + 1] = { text = _("Save"), callback = function()
            keep()
            UIManager:close(d)
            self:saveRecipe(draft)
        end }
    end
    d = InputDialog:new{
        title = step.title, input = draft[step.key] or "", input_hint = step.hint,
        allow_newline = step.lines or nil, fullscreen = step.lines or nil, cursor_at_end = true,
        buttons = { row },
    }
    UIManager:show(d)
    d:onShowKeyboard()
    self.draft_dialog = d
    return d
end

--- Send what was typed to Mealie, then show the new recipe. If it can't
--- be sent, what was typed isn't lost: Try again opens it where it was.
function Recipes:saveRecipe(draft)
    local client = Recipes.client(self.plugin)
    draft.category = self.filter.category and self:categoryFor(self.filter.category.id) or nil
    Net().run(function()
        local msg = InfoMessage:new{ text = _("Saving to Mealie…"), timeout = 0 }
        UIManager:show(msg)
        Async().run(nil, function() return client:createRecipe(draft) end, function(slug, err)
            UIManager:close(msg)
            if not slug then
                Log.warn("recipes: a new recipe couldn't be saved:", tostring(err))
                return confirm(M().why(err) .. "\n\n" .. _("What you typed is kept."), _("Try again"),
                    function() self:saveRecipe(draft) end, function() self:writeRecipe(draft, #Recipes.DRAFT_STEPS) end, _("Edit"))
            end
            Log.info("recipes: a new recipe saved" .. (err == "half" and ", without its ingredients and steps" or ""))
            self:created(slug, err == "half" and _("Mealie made the recipe but didn't take its ingredients and steps. Add them in Mealie.") or nil)
        end, "recipe new")
    end, { reason = "Mealie" })
end

--- The category with this id as Mealie has it ({ id, name, slug }), from
--- the ones fetched with the list.
function Recipes:categoryFor(id)
    for _i, c in ipairs(self.cats or {}) do
        if c.id == id and c.slug then return c end
    end
end

--- From a web address: Mealie reads the recipe from the page itself.
function Recipes:importRecipe(typed)
    local InputDialog = require("ui/widget/inputdialog")
    local client = Recipes.client(self.plugin)
    local d
    d = InputDialog:new{
        title = _("A recipe's web address"), input = typed or "", input_hint = "https://",
        description = _("Mealie opens the page and reads the recipe from it."),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
            { text = _("Add to Mealie"), is_enter_default = true, callback = function()
                local url = d:getInputText()
                UIManager:close(d)
                Net().run(function()
                    local msg = require("gzreader_noticebar").message(InfoMessage, { text = _("Mealie is reading the page…") })
                    UIManager:show(msg)
                    Async().run(nil, function() return client:importUrl(url) end, function(slug, err)
                        UIManager:close(msg)
                        if not slug then
                            Log.warn("recipes: a recipe couldn't be added from a web address:", tostring(err))
                            return confirm(M().why(err), _("Try again"), function() self:importRecipe(url) end)
                        end
                        Log.info("recipes: a recipe added from a web address")
                        self:created(slug)
                    end, "recipe from the web", { timeout = 120 })
                end, { reason = "Mealie" })
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
    return d
end

--- A recipe was just made: the list again (it's in it now), and the recipe
--- itself, opened. `note`: something to say first.
function Recipes:created(slug, note)
    if note then info(note, 6) end
    if not self.closed then self:refresh(true) end
    local client = Recipes.client(self.plugin)
    Async().run(nil, function() return client:fetchRecipe(slug) end, function(r)
        if not r then return info(_("Saved to Mealie.")) end
        M().saveRecipe(r)
        Recipes.showRecipe(r)
    end, "recipe made")
end

---------------------------------------------------------------- a recipe

--- A recipe's page: its name on top, the text below (KOReader's text
--- window: page keys and swipes turn its pages).
function Recipes.showRecipe(r, note)
    -- the Bookshelf view: a page of the cookbook binder (gzreader_recipepage.lua)
    -- or an index card from the recipe box (gzreader_recipecard.lua)
    local ok, card = pcall(function()
        local Page = require("gzreader_recipepage")
        if Page.applies() then return Page.show(r) end
        local Card = require("gzreader_recipecard")
        if Card.applies() then return Card.show(r) end
        return nil
    end)
    if ok and card then return card end
    if not ok then Log.warn("recipe card:", tostring(card)) end
    local TextViewer = require("ui/widget/textviewer")
    local text = M().pageText(r)
    if note then text = note .. "\n\n" .. text end
    local viewer = TextViewer:new{ title = r.name, text = text, justified = false }
    UIManager:show(viewer)
    return viewer
end

--- Open a recipe from the list. One kept on the Kindle opens at once (and
--- is fetched again quietly, for the next time, when Wi-Fi is on); another
--- is fetched first.
function Recipes:open(item)
    local client = Recipes.client(self.plugin)
    local slug = item.slug
    local kept = M().loadRecipe(slug)
    if kept then
        Log.info("recipes: a recipe opened from the Kindle's copy")
        Recipes.showRecipe(kept)
        Net().run(function()
            Async().run(nil, function() return client:fetchRecipe(slug) end, function(r)
                if r then M().saveRecipe(r) end
            end, "recipe again")
        end, { reason = "Mealie", quiet = true })
        return
    end
    Net().run(function()
        local msg = InfoMessage:new{ text = T(_("Opening %1…"), item.name), timeout = 0 }
        UIManager:show(msg)
        Async().run(nil, function() return client:fetchRecipe(slug) end, function(r, err)
            UIManager:close(msg)
            if self.closed then return end
            if not r then
                Log.warn("recipes: couldn't open a recipe:", tostring(err))
                return info(M().why(err))
            end
            M().saveRecipe(r)
            Log.info("recipes: a recipe opened,", #r.ingredients, "ingredient lines,", #r.steps, "step lines")
            Recipes.showRecipe(r)
        end, "recipe")
    end, { reason = "Mealie" })
end

---------------------------------------------------------------- the tab

--- The Recipes tab (ZenOS's tab bar).
function Recipes.show(plugin)
    pcall(function() require("gzreader_tabs").closeOthers(Recipes.TAB_ID) end)
    local self = Recipes.new(plugin)
    local connected = Recipes.client(plugin):isConnected()
    self.list = connected and M().loadList() or nil
    self.cats = self.list and self.list.cats or nil
    local over_name, nav_id = require("gzreader_tabs").frame(Recipes.TAB_ID)
    self.menu = Menu:new{
        title = _("Recipes"), item_table = self:rootItems(), covers_fullscreen = true, is_borderless = true,
        is_popout = false, title_bar_fm_style = true,
        -- (no empty subtitle line under the status row: Menu.init adds one with the fm style;
        --  false keeps it from doing so and the title bar from drawing it, as ZenOS's OPDS browser)
        subtitle = false,
        -- (over a book: full screen, no tab bar: gzreader_tabs.lua's Tabs.frame)
        name = over_name, _gz_navbar_tab_id = nav_id,
        onMenuSelect = function(_m, item) if item.callback then item.callback() end return true end,
    }
    self.menu._gz_navbar_tab_id = Recipes.TAB_ID
    self.menu.key_events = self.menu.key_events or {}
    self.menu.key_events.LeftButtonTap = nil
    pcall(require("gzreader_tabs").decorate, self.menu, _("Recipes"))
    require("gzreader_rows").apply(self.menu)
    -- the Bookshelf view: a recipe box, the recipes as its cards (gzreader_recipebox.lua),
    -- or the cookbook binder over it (gzreader_recipebinder.lua): the look chosen is drawn
    pcall(function() require("gzreader_recipebox").apply(self) end)
    pcall(function() require("gzreader_recipebinder").apply(self) end)
    -- Alt + Q, W, E… switch the bottom tabs (as in the other tabs)
    local digits = { "1", "2", "3", "4", "5", "6", "7", "8", "9" }
    local row = { "Q", "W", "E", "R", "T", "Y", "U", "I", "O" }
    self.menu.key_events.GzTabKey = { { digits }, { "Alt", digits }, { "Alt", row } }
    self.menu.onGzTabKey = function(menu, _args, key)
        UIManager:close(menu)
        UIManager:nextTick(function()
            local FileManager = require("apps/filemanager/filemanager")
            local fc = FileManager.instance and FileManager.instance.file_chooser
            if fc and fc.onKeyPress then fc:onKeyPress(key) end
        end)
        return true
    end
    local orig_close = self.menu.onCloseWidget
    self.menu.onCloseWidget = function(m, ...)
        self.closed = true
        if Recipes.instance == self then Recipes.instance = nil end
        if orig_close then return orig_close(m, ...) end
    end
    Recipes.instance = self
    UIManager:show(self.menu)
    -- (nothing kept yet: fetched now, Wi-Fi turned on for it; otherwise only when Wi-Fi is on)
    if connected and not Recipes.noWifi() then self:refresh(self.list == nil) end
    return self
end

---------------------------------------------------------------- connecting

--- How to connect (in the tab and in Settings). after() once connected.
function Recipes.connectItems(plugin, after)
    local Rows = require("gzreader_rows")
    return Rows.mark({
        { text = _("Connect with QR code"), gz_icon = "send", callback = function() Recipes.qrConnect(plugin, after) end },
        { text = _("Connect by typing"), gz_icon = "keyboard", callback = function() Recipes.typeConnect(plugin, after) end },
        Rows.about(_("About Mealie"), _("The Recipes tab shows the recipes of your Mealie (mealie.io), a recipe manager you host yourself: search them, pick a category, and read one with its ingredients and steps. GZreader talks to Mealie directly.\n\nThere are two ways to sign in.\n\nAn API token: in Mealie open your profile → API tokens → Generate, and paste it with Mealie's address. Connect by typing does this on the Kindle.\n\nSingle sign-on, if your Mealie signs you in through an identity provider: Connect with QR code opens a page on your phone with a Sign in with single sign-on button. GZreader then asks Mealie for an API token of its own, named GZreader in your profile.\n\nEither way the Kindle keeps a token, never your password.")),
    })
end

local function connected(plugin, after)
    local st = store(plugin)
    info(T(_("Connected to Mealie as %1."), st.name or st.username or "?"), 3)
    if after then after() end
end

--- Connect with QR code: the phone page (gzreader_phone.lua), at Recipes.
function Recipes.qrConnect(plugin, after)
    Net().run(function()
        require("gzreader_phone").open(plugin, { section = "recipes", on_close = function(changes)
            if changes.recipes and Recipes.client(plugin):isConnected() and after then after() end
        end })
    end, { reason = "connecting to Mealie" })
end

--- Address and API token typed on the Kindle.
function Recipes.typeConnect(plugin, after)
    local MultiInputDialog = require("ui/widget/multiinputdialog")
    local d
    d = MultiInputDialog:new{
        title = _("Connect to Mealie"),
        fields = {
            { description = _("Mealie address"), text = store(plugin).server or "", hint = "mealie.example.com" },
            { description = _("API token"), text = "", hint = _("your profile → API tokens in Mealie"), text_type = "password" },
        },
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
            { text = _("Connect"), is_enter_default = true, callback = function()
                local f = d:getFields()
                UIManager:close(d)
                Net().run(function()
                    local ok, err = M().connect(plugin, f[1], f[2])
                    if ok then connected(plugin, after) else info(err) end
                end, { reason = "connecting to Mealie" })
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
    return d
end

---------------------------------------------------------------- Settings

--- Settings → Accounts and services → Recipes → Look: how the tab looks in
--- the Bookshelf view. `changed()` after a change (the open tab redrawn).
function Recipes.lookItem(changed)
    local Binder = require("gzreader_recipebinder")
    local function choice(look, text, help)
        return {
            text = text, help_text = help, radio = true,
            checked_func = function() return Binder.look() == look end,
            callback = function()
                Binder.setLook(look)
                if changed then changed() end
            end,
        }
    end
    return {
        text_func = function()
            return T(_("Look: %1"), Binder.look() == "box" and _("Recipe box") or _("Cookbook binder"))
        end,
        help_text = _("How the Recipes tab looks in the Bookshelf view (View, in the quick panel). The other views show a list."),
        sub_item_table = {
            choice("binder", _("Cookbook binder"), _("A ring binder open at its contents, the categories as divider tabs; a recipe is a page of it, with Cook along: one step at a time, with a kitchen timer.")),
            choice("box", _("Recipe box"), _("A recipe box on the counter, the categories as its dividers; a recipe is an index card.")),
        },
    }
end

--- Settings → Accounts and services → Recipes.
function Recipes.settingsItems(plugin)
    local function closeTouchMenu(tm) if tm and tm.closeMenu then pcall(tm.closeMenu, tm) end end
    local function refreshTab()
        if Recipes.instance and not Recipes.instance.closed then Recipes.instance:reload() end
    end
    local items = {}
    local is_connected = Recipes.client(plugin):isConnected()
    if is_connected then
        items[#items + 1] = {
            text_func = function()
                local s = store(plugin)
                return T(_("Connected: %1 · %2"), s.name or s.username or "Mealie", (tostring(s.server or ""):gsub("^https?://", "")))
            end,
            enabled = false, separator = true,
        }
    else
        for _i, it in ipairs(Recipes.connectItems(plugin, refreshTab)) do
            local cb = it.callback
            it.callback = function(tm) closeTouchMenu(tm); cb() end
            items[#items + 1] = it
        end
        items[#items].separator = true
    end
    items[#items + 1] = {
        text = _("Recipes tab"), icon_file = Recipes.ICON,
        help_text = _("Its own tab in the tab bar, with your Mealie recipes. It can also be turned on or moved in Settings → Home and tabs → Tab bar → Tabs."),
        checked_func = Recipes.tabShown,
        callback = function() Recipes.setTabShown(not Recipes.tabShown()) end,
    }
    if is_connected then
        local made = store(plugin).token_id ~= nil
        items[#items + 1] = {
            text = _("Disconnect"),
            keep_menu_open = true,
            callback = function(tm)
                confirm(made
                        and _("Disconnect from Mealie? Its address and token are removed from the Kindle, with the recipes kept here. GZreader also asks Mealie to delete the token it made (named GZreader in your profile → API tokens).")
                        or _("Disconnect from Mealie? Its address and token are removed from the Kindle, with the recipes kept here (the token still works until you delete it in Mealie: your profile → API tokens)."),
                    _("Disconnect"), function()
                        M().disconnect(plugin)
                        closeTouchMenu(tm)
                        refreshTab()
                    end)
            end,
        }
    end
    items[#items + 1] = Recipes.lookItem(function()
        if Recipes.instance and not Recipes.instance.closed then Recipes.instance:redraw(true) end
    end)
    return items
end

return Recipes
