--[[--
Paper packs: more pages to draw and write on that aren't part of GZreader
(grids and guides, music, paper games, work, school; all GZreader's own,
made by tools/gzreader/make_paper_packs.py). Each pack is downloaded from the
Paper window's "+ Packs" tab and kept on the Kindle (gzreader_packs.lua:
<data>/papers/). A pack's paper is a paper like the others: "pack:<id>",
its picture a letter page at Memos' stored size, its tile the small picture
the window shows.

A Kindle joined to a device hub gets its packs from the hub instead of the
site (its manager edits them on the hub's Papers page: new packs, your own
backgrounds uploaded, the order): the same list and files from the hub's
/api/v1/papers/. The Kindle has only the packs downloaded there, kept as the
hub has them (M.syncHub, when a check-in says the hub's changed).

A page drawn on a pack's paper keeps the picture in the drawing itself, so
it stays on its paper when the pack is taken off the Kindle.
]]

local Packs = require("gzreader_packs")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")

local M = {
    TAB = "packs", -- the Paper window's tab for getting packs
    TAB_OF = "packtab:", -- a downloaded pack's own tab: TAB_OF .. its slug
    MANAGE = "\0manage", -- its "Get packs" chip (not a group's name)
    store = Packs.new{ kind = "papers", types = { png = true }, max_file = 700 * 1024, max_side = 1440, builtin = true,
        max_book = 24 * 1024 * 1024 },
    -- a device hub's own packs of GZreader's papers (gzhub/builtin_papers): each, downloaded, takes the place of GZreader's tab
    BUILTIN_TABS = { ["gzreader-paper"] = "paper", ["gzreader-planners"] = "plan", ["gzreader-health"] = "health", ["gzreader-money"] = "money" },
}

--- How this Kindle fetches paper packs (gzreader_packs.lua: fetch(path, max)):
--- from its hub when it's joined to one (the hub's Papers page), else from GZreader's site.
function M.fetcher(plugin) return M.store:fetcher(plugin) end

--- Whether the packs are the hub's.
function M.fromHub(plugin) return Packs.fromHub(plugin) end

--- The downloaded packs brought up to date with the hub's, in the background (a check-in said they changed).
function M.syncHub(plugin, on_done)
    return M.store:syncHub(plugin, function(ok, err)
        M._groups = nil
        if on_done then on_done(ok, err) end
    end)
end

--- The downloaded packs as the Paper window's groups: { { label, slug, items = { paper } } },
--- a paper being { id = "pack:<id>", label, path, tile, w, h, pack }.
function M.groups()
    local list = M.store:installed()
    if M._groups and M._from == list then return M._groups end
    local out = {}
    for _i, pk in ipairs(list.packs) do
        local g = { label = pk.name, slug = pk.slug, tint = Packs.colour(pk.tint), edge = Packs.colour(pk.edge), items = {} }
        for _k, it in ipairs(pk.items) do
            local path = it.type ~= "builtin" and M.store:fileOf(it) or nil
            if it.type == "builtin" then
                -- one of GZreader's own pages, as the hub arranged it: the Kindle's own paper, under the hub's name
                local NP = require("gzreader_notepaper")
                local own = NP.get(it.ref) or NP.book(it.ref)
                if own then
                    g.items[#g.items + 1] = setmetatable({ label = it.name ~= "" and it.name or own.label, pack = pk.slug, builtin = true,
                        group = it.group, tags = it.tags or pk.tags }, { __index = own })
                end
            elseif lfs.attributes(path, "mode") == "file" then
                local tile = M.store:tileOf(it)
                local item = { id = "pack:" .. it.id, label = it.name ~= "" and it.name or pk.name, path = path, tags = it.tags or pk.tags,
                    tile = tile and lfs.attributes(tile, "mode") == "file" and tile or nil, w = it.w, h = it.h, pack = pk.slug, group = it.group }
                if it.type == "pdf" then
                    -- The cover is a tile. The original is never a drawing background.
                    item.id, item.create_only, item.pdf, item.path = "book:" .. it.id, true, path, nil
                end
                g.items[#g.items + 1] = item
            end
        end
        if #g.items > 0 then out[#out + 1] = g end
    end
    M._groups, M._from = out, list
    return out
end

--- The downloaded packs as the Paper window's tabs, one a pack after GZreader's own: { { id ("packtab:<slug>"),
--- label, tint, edge, groups = { { label, items } } } }. A pack's sub-packs are its groups (its chips); its papers
--- in none come first, under the pack's name.
function M.tabs()
    local out = {}
    for _i, g in ipairs(M.groups()) do
        local pk
        for _k, one in ipairs(M.store:installed().packs) do if one.slug == g.slug then pk = one end end
        local groups = {}
        local by = {}
        local loose = { label = g.label, items = {} }
        groups[1] = loose
        for _k, name in ipairs(pk and pk.groups or {}) do
            by[name] = { label = name, items = {} }
            groups[#groups + 1] = by[name]
        end
        for _k, paper in ipairs(g.items) do
            local into = by[rawget(paper, "group") or ""] or loose
            into.items[#into.items + 1] = paper
        end
        local kept = {}
        for _k, one in ipairs(groups) do if #one.items > 0 then kept[#kept + 1] = one end end
        out[#out + 1] = { id = M.TAB_OF .. g.slug, label = g.label, tint = g.tint, edge = g.edge, groups = kept, pack = g.slug,
            replaces = M.BUILTIN_TABS[g.slug] }
    end
    return out
end

--- A fresh list for the new note. Recent or preselected built-in pages may
--- come from Notepaper's own list without the hub's pack information.
function M.tagsFor(id, item)
    if not (item and item.pack) then
        for _i, group in ipairs(M.groups()) do
            for _j, paper in ipairs(group.items) do
                if paper.id == id then return M.tagsFor(id, paper) end
            end
        end
    elseif item.tags ~= nil then
        local tags = {}
        for tag in item.tags:gmatch("%S+") do tags[#tags + 1] = tag end
        return tags
    end
end

--- Every downloaded pack's papers, in the packs' order.
function M.papers()
    local out = {}
    for _i, g in ipairs(M.groups()) do
        for _k, p in ipairs(g.items) do
            if not p.builtin and not p.create_only then out[#out + 1] = p end -- (GZreader's own pages are among its papers already)
        end
    end
    return out
end

--- Paper `id` ("pack:<id>") when its pack is on this Kindle.
function M.get(id)
    for _i, p in ipairs(M.papers()) do if p.id == id then return p end end
end

--- Why fetching failed, in words.
function M.why(err)
    if err == "write" then return _("Couldn't save the pack. Check the free space on your Kindle and try again.") end
    if err == "unreachable" then return _("Couldn't reach GZreader's paper packs. Check the Wi-Fi and try again.") end
    if err == "hub_unreachable" then return _("Couldn't reach your hub for the paper packs. Check the Wi-Fi and try again.") end
    if err == "not_the_file" or err == "not_a_picture" then return _("A page didn't arrive as it should have, so the pack wasn't kept. Try again.") end
    return _("Couldn't fetch the paper packs.") .. " (" .. tostring(err) .. ")"
end

return M
