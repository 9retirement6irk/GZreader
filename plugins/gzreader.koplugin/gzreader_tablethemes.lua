-- Store the choice for the next game separately from a live table or saved hand.
-- Presets plus the signed-in owner’s library from check-in.
local _ = require("gettext")
local Themes = {}
local cards = { "Harbour", "Night Sky", "Garden", "Woodland" }
Themes.names = {
    lastcard = cards, propertysets = cards,
    propertylane = { "Harbour Town", "Outer Space", "Storybook", "Winter Holiday" },
}
Themes.suits = { {"Reef","Wave","Shell","Sail"}, {"Moon","Sun","Star","Comet"}, {"Rose","Lily","Fern","Ivy"}, {"Owl","Hare","Fox","Bear"} }
Themes.districts = { {"Reef","Wave","Shell","Sail"}, {"Moon","Sun","Star","Comet"}, {"Castle","Fable","Glen","Magic"}, {"Frost","Snow","Ice","Pine"} }

function Themes.options(plugin, kind)
    local hub = plugin.store.hub
    local names, decks = {}, {}
    for i, name in ipairs(Themes.names[kind] or {}) do names[i] = name end
    if (kind == "lastcard" or kind == "propertysets") and type(hub)=="table" and (not hub.guest or hub.guest == "") and type(hub.card_themes) == "table" then
        for _i, deck in ipairs(hub.card_themes) do
            if type(deck) == "table" and type(deck.label) == "string" and type(deck.names) == "table"
                and #deck.names == 5 and type(deck.names[1]) == "string" and type(deck.names[2]) == "string"
                and type(deck.names[3]) == "string" and type(deck.names[4]) == "string" and type(deck.names[5]) == "string" then
                names[#names+1] = deck.label
                decks[#names] = deck.names
            end
        end
    end
    return names, decks
end

function Themes.index(plugin, kind)
    local saved = plugin.store.table_themes
    for i, title in ipairs(Themes.options(plugin, kind)) do
        if saved and saved[kind] == title then return i end
    end
    return 1
end

function Themes.set(plugin, kind, index)
    local store = plugin.store
    store.table_themes = store.table_themes or {}
    store.table_themes[kind] = Themes.options(plugin, kind)[index]
    plugin:save()
end

function Themes.apply(plugin, body)
    local names = Themes.names[body.kind] and Themes.options(plugin, body.kind)
    if names and body.setup then body.setup.theme = names[Themes.index(plugin, body.kind)] end
end

-- Save a reviewed theme without needing another player or an open table.
function Themes.create(plugin, kind, back)
    local UI = require("ui/uimanager")
    local AI = require("gzreader_ai")
    local HG = require("gzreader_hubgames")
    local st = plugin.store.hub
    local function active() return st and plugin.store.hub == st and not HG.guest(plugin) end
    local function message(text)
        UI:show(require("ui/widget/infomessage"):new{text=text})
    end
    if not AI.ready(plugin) then return message(_("Set up AI first, or make a set on the hub under Customization → Card themes.")) end
    local function save(answer)
        if not active() then return end
        HG.request(plugin, "POST", "/api/v1/games/card-theme", {names=answer}, function(code,data)
            if not active() then return end
            if code==200 and type(data)=="table" and type(data.card_themes)=="table" then
                st.card_themes=data.card_themes
                for i,name in ipairs(Themes.options(plugin,kind)) do
                    if name==data.selected then
                        Themes.set(plugin,kind,i)
                        return back()
                    end
                end
            end
            if type(data)=="table" and data.error=="theme_limit" then
                return message(_("Your collection is full. Delete a set under Customization → Card themes."))
            end
            message(_("Could not save this set. Check the hub connection and try five different short names."))
        end)
    end
    local box
    box = require("ui/widget/inputdialog"):new{
        title=_("Generate a card theme"),
        description=_("Describe your theme. Review the title and four names before saving them to your hub."),
        buttons={{
            {text=_("Cancel"),callback=function() UI:close(box); back() end},
            {text=_("Generate"),is_enter_default=true,callback=function()
                local wish = require("gzreader_gameboard").wish(box:getInputText())
                if not wish then return end
                UI:close(box)
                local wait = require("ui/widget/infomessage"):new{text=_("Making a theme…")}
                UI:show(wait)
                AI.ask(plugin, {system="Return exactly five lines, letters and spaces only. Invent a title (16 characters max) then four distinct suit names (8 characters max).",
                    text=wish, max_tokens=180, timeout=60, what="table theme"},function(answer)
                    UI:close(wait)
                    if not active() then return end
                    if type(answer)~="string" or #answer>360 then return message(_("No theme returned. Try again.")) end
                    UI:show(require("ui/widget/confirmbox"):new{
                        text=_("Save to Hub customization and use for your next game?").."\n\n"..answer,
                        ok_text=_("Save theme"), ok_callback=function() save(answer) end, cancel_callback=back,
                    })
                end)
            end},
        }},
    }
    UI:show(box)
    box:onShowKeyboard()
end

return Themes
