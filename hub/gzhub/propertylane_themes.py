"""Property Lane's themes: what the places, the two decks and the corners are called (gzhub/tables_propertylane.py).

A theme changes names only: the board, the prices, the rents and what each card does are the game's own, the same
in every theme. The names and the wording are GZreader's own, made up for it.

A theme: {id, title, money (what's written before a sum), start, jail (as in "went to …": with its article), rest,
gotojail, taxes: [2], decks: [the Luck deck's name, the Fund deck's name], stations: [4, in the board's order],
works: [2], streets: [22, in the board's order: two, six threes, two], cards: {a card's id: its own first sentence
for this theme} (optional)}.
"""

THEMES = [
    {
        "id": "harbour", "title": "Harbour Town", "money": "$", "start": "Start", "jail": "jail", "rest": "The Bandstand", "gotojail": "Go to jail",
        "taxes": ["Harbour dues", "Mooring fee"], "decks": ["Luck", "Town Fund"],
        "stations": ["Ferry Terminal", "Tram Depot", "Coach Station", "Railway Station"], "works": ["Tidal Mill", "Lamp Company"],
        "streets": ["Mill Lane", "Ferry Lane", "Quay Street", "Anchor Row", "Lantern Walk", "Baker's Row", "Cooper's Yard", "Tanner's Gate",
                    "Orchard Road", "Meadow Rise", "Chestnut Avenue", "Market Square", "Fountain Court", "Clocktower Place",
                    "Harbour Parade", "Lighthouse Hill", "Regatta Row", "Garden Crescent", "Lime Tree Walk", "Belvedere Road",
                    "Castle Terrace", "Crown Esplanade"],
    },
    {
        "id": "space", "title": "Outer Space", "money": "$", "start": "Launch Pad", "jail": "the brig", "rest": "Zero-G Lounge", "gotojail": "Go to the brig",
        "taxes": ["Fuel duty", "Docking fee"], "decks": ["Signal", "Supply Drop"],
        "stations": ["Alpha Spaceport", "Beta Spaceport", "Gamma Spaceport", "Delta Spaceport"], "works": ["Solar Array", "Oxygen Plant"],
        "streets": ["Dust Crater", "Rubble Ridge", "Comet Trail", "Asteroid Alley", "Meteor Row", "Lunar Lane", "Crater Court", "Moonbase Way",
                    "Rocket Road", "Booster Lane", "Orbit Avenue", "Ring Road", "Red Planet Rise", "Gas Giant Junction",
                    "Nebula Drive", "Pulsar Parade", "Quasar Quay", "Galaxy Gardens", "Starlight Crescent", "Supernova Square",
                    "Cosmos Heights", "Milky Way"],
        "cards": {"L7": "Your moon rocks sell well at the market.", "L12": "A fine for flying too fast near the station.", "F15": "Second prize in the rocket-building show."},
    },
    {
        "id": "storybook", "title": "Storybook", "money": "$", "start": "Once Upon a Time", "jail": "the tower", "rest": "Picnic Glade", "gotojail": "Go to the tower",
        "taxes": ["Troll's toll", "Dragon's due"], "decks": ["Wish", "Tale"],
        "stations": ["Pumpkin Coach", "Flying Broom", "Swan Boat", "Magic Carpet"], "works": ["Fairy Dust Mill", "Wishing Well"],
        "streets": ["Pumpkin Patch", "Mushroom Ring", "Gingerbread Lane", "Beanstalk Row", "Breadcrumb Trail", "Three Bears' Wood", "Woodcutter's Path",
                    "Spinning Wheel Yard", "Glass Slipper Street", "Pea Mattress Mews", "Golden Goose Green", "Wishing Star Way", "Magic Mirror Court",
                    "Rose Briar Garden", "Seven League Road", "Flying Carpet Bazaar", "Genie's Square", "Dragon's Hoard Hill", "Giant's Table",
                    "Unicorn Meadow", "Wizard's Tower", "Cloud Castle"],
        "cards": {"L7": "Your magic beans sell well at the market.", "L12": "A fine for riding a broom too fast.", "F15": "Second prize in the pumpkin show."},
    },
    {
        "id": "winter", "title": "Winter Holiday", "money": "$", "start": "Start", "jail": "the snowdrift", "rest": "Hot Chocolate Hut", "gotojail": "Get snowed in",
        "taxes": ["Wrapping paper bill", "Tinsel tax"], "decks": ["Cracker", "Stocking"],
        "stations": ["Husky Sled Post", "Ski Lift", "Snow Train Halt", "Sleigh Landing"], "works": ["Toy Workshop", "Cocoa Kitchen"],
        "streets": ["Snowball Lane", "Icicle Alley", "Mitten Street", "Scarf Row", "Woolly Hat Walk", "Gingerbread Row", "Candy Cane Lane", "Sugarplum Court",
                    "Sleigh Bell Road", "Reindeer Rise", "Snowman Square", "Holly Hill", "Mistletoe Mews", "Ivy Green",
                    "Carol Singers' Corner", "Lantern Parade", "Fireside Place", "Frost Fair", "Skaters' Pond", "Toboggan Run",
                    "Star Tree Square", "North Pole Plaza"],
        "cards": {"L7": "Your mince pies sell well at the fair.", "L12": "A fine for sledging too fast.", "F15": "Second prize in the snowman show."},
    },
]

NAME_MAX = 26  # (letters in a place's name: it has to fit a line of the board's panel on a small Kindle)


def by_id(theme_id):
    for theme in THEMES:
        if theme["id"] == theme_id:
            return theme
    return THEMES[0]


def ids():
    return [theme["id"] for theme in THEMES]


def problems(theme):
    """What's wrong with a theme, as a list of words (empty: nothing). A theme made elsewhere (the AI's) is checked
    with this before it's kept."""
    wrong = []

    def text(value, most=NAME_MAX):
        # (no braces: a line about a move names its players as {0}, {1}…, and a place's name goes into such lines)
        return isinstance(value, str) and 0 < len(value.strip()) <= most and not any(mark in value for mark in "\n{}")

    for key in ("title", "start", "jail", "rest", "gotojail"):
        if not text(theme.get(key)):
            wrong.append(key)
    if not text(theme.get("money"), 3):
        wrong.append("money")
    names = []
    for key, count in (("taxes", 2), ("decks", 2), ("stations", 4), ("works", 2), ("streets", 22)):
        items = theme.get(key)
        if not isinstance(items, list) or len(items) != count or not all(text(item) for item in items):
            wrong.append(key)
        else:
            names += [item.strip().lower() for item in items]
    if len(set(names)) != len(names):
        wrong.append("twice")  # (two places of one name: a deed wouldn't say which)
    cards = theme.get("cards", {})
    if not isinstance(cards, dict) or not all(isinstance(k, str) and text(v, 120) for k, v in cards.items()):
        wrong.append("cards")
    return wrong


def district_theme(labels):
    """Expand four host-approved names into a complete board, with fixed rules and no generated actions."""
    title, *districts = labels
    theme = dict(THEMES[0], id="custom", title=title)
    suffixes = ("Lane", "Row", "Road", "Hill", "Park", "Square")
    theme["streets"] = [districts[i % 4] + " " + suffixes[i // 4] for i in range(22)]
    theme["stations"] = [name + " Station" for name in districts]
    theme["works"] = [name + " Works" for name in districts[:2]]
    theme["taxes"] = [name + " Tax" for name in districts[2:]]
    theme["decks"] = [districts[0] + " News", districts[1] + " Post"]
    theme["start"] = districts[0] + " Gate"
    theme["rest"] = districts[1] + " Green"
    return theme
