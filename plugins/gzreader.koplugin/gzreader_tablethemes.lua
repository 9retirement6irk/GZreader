-- Store the choice for the next game separately from a live table or saved hand.
-- These titles are also the Hub's allowlist. Translate only for display.
local Themes = {}
local cards = { "Harbour", "Night Sky", "Garden", "Woodland" }
Themes.names = {
    lastcard = cards, propertysets = cards,
    propertylane = { "Harbour Town", "Outer Space", "Storybook", "Winter Holiday" },
}
Themes.suits = { {"Reef","Wave","Shell","Sail"}, {"Moon","Sun","Star","Comet"}, {"Rose","Lily","Fern","Ivy"}, {"Owl","Hare","Fox","Bear"} }
Themes.districts = { {"Reef","Wave","Shell","Sail"}, {"Moon","Sun","Star","Comet"}, {"Castle","Fable","Glen","Magic"}, {"Frost","Snow","Ice","Pine"} }

function Themes.index(plugin, kind)
    local saved = plugin.store.table_themes
    for i, title in ipairs(Themes.names[kind] or {}) do
        if saved and saved[kind] == title then return i end
    end
    return 1
end

function Themes.set(plugin, kind, index)
    local store = plugin.store
    store.table_themes = store.table_themes or {}
    store.table_themes[kind] = Themes.names[kind][index]
    plugin:save()
end

function Themes.apply(plugin, body)
    local names = Themes.names[body.kind]
    if names and body.setup then body.setup.theme = names[Themes.index(plugin, body.kind)] end
end

return Themes
