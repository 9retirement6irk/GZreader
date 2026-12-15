--[[--
The books that go with a book, for the foot of its page (gzreader_bookpage.lua),
as BookOrbit's book page has them: More in series (when the book is in one and
the server has others of it), By author (others by its first author), Similar
(what the server recommends). A section with nothing in it isn't offered.

- BookOrbit gives all three with the book's page (its e-reader catalog's
  relatedSections): gzreader_bookorbit.lua's related().
- Grimmory: the series and the author from its book list, Similar from
  GET /api/v1/books/{id}/recommendations: gzreader_api.lua's recommendations().
- A Kindle without Wi-Fi (the copy from the sync page): the series and the
  author from the copy, no Similar.
]]

local _ = require("gettext")

local Related = {}

Related.MAX = 8 -- (as BookOrbit shows)
Related.ORDER = { "series", "author", "similar" }
Related.LABELS = { series = _("More in series"), author = _("By author"), similar = _("Similar") }

local function key(id) return tostring(id) end

--- The sections to offer (pure: run_tests.lua). `lists`: { series = { books }, author = { … },
--- similar = { … } } as the servers gave them; `book`: the page's. → { { id, label, books } … }, in
--- that order, without the book itself, a book shown once (the series' aren't repeated under the
--- author, nor either under Similar), 8 at most each, the series in its order, none empty.
function Related.sections(lists, book)
    lists = type(lists) == "table" and lists or {}
    local seen = { [key(book and book.id)] = true }
    local out = {}
    for _i, id in ipairs(Related.ORDER) do
        local books = {}
        for _j, b in ipairs(type(lists[id]) == "table" and lists[id] or {}) do
            if type(b) == "table" and b.id ~= nil and not seen[key(b.id)] and #books < Related.MAX then
                books[#books + 1] = b
            end
        end
        if id == "series" then
            -- (stable: books with no number keep the server's order, after the numbered ones)
            for i, b in ipairs(books) do b.gz_at = i end
            table.sort(books, function(a, b)
                local na, nb = tonumber(a.seriesNumber), tonumber(b.seriesNumber)
                if na and nb and na ~= nb then return na < nb end
                if (na ~= nil) ~= (nb ~= nil) then return na ~= nil end
                return a.gz_at < b.gz_at
            end)
            for _j, b in ipairs(books) do b.gz_at = nil end
        end
        for _j, b in ipairs(books) do seen[key(b.id)] = true end
        if #books > 0 then out[#out + 1] = { id = id, label = Related.LABELS[id], books = books } end
    end
    return out
end

--- What a cover in the row says under it (pure): the series' number before the title in its series.
function Related.caption(section_id, b)
    local title = type(b.title) == "string" and b.title or "?"
    local n = section_id == "series" and tonumber(b.seriesNumber)
    if n then return ((n == math.floor(n)) and string.format("%d", n) or tostring(n)) .. ". " .. title end
    return title
end

--- The books to show from `books` on page `page` (from 1) with `fit` covers across (pure):
--- → first, last, pages.
function Related.window(count, fit, page)
    fit = math.max(1, fit)
    local pages = math.max(1, math.ceil(count / fit))
    page = ((math.max(1, page or 1) - 1) % pages) + 1
    local first = (page - 1) * fit + 1
    return first, math.min(count, first + fit - 1), pages, page
end

--- The lists from the server (run in a background process, gzreader_async.lua): `api`'s own
--- related() when it has one (BookOrbit), else the series and the author from the book list and
--- Similar from the recommendations. `book`: { id, seriesName, authors }.
function Related.gather(api, book)
    -- (a book that isn't on the server, such as one copied onto the Kindle: by its series and author only)
    if book.id ~= nil and type(api.related) == "function" then return api:related(book) end
    local out = {}
    local function page(params)
        params.page, params.size, params.fileType = 0, 20, api.READABLE_TYPES
        local ok, data = pcall(api.listBooks, api, params)
        return ok and type(data) == "table" and type(data.content) == "table" and data.content or nil
    end
    if type(book.seriesName) == "string" and book.seriesName ~= "" then
        out.series = page{ series = book.seriesName, sort = "seriesNumber", dir = "asc" }
    end
    local author = type(book.authors) == "table" and book.authors[1]
    if type(author) == "string" and author ~= "" then
        out.author = page{ authors = author, sort = "title", dir = "asc" }
    end
    if book.id ~= nil and type(api.recommendations) == "function" then
        local ok, list = pcall(api.recommendations, api, book.id, 16)
        if ok and type(list) == "table" then out.similar = list end
    end
    return out
end

return Related
