--[[--
The game board's own themes (gzreader_gameboard.lua): words for the seasons
and for categories, 28 for each, each with a short crossword clue. Plain A–Z words of 3
to 10 letters (the word search takes those of 8 or fewer, the scramble 4 to
9). English, as the puzzles' own list is.

THEMES = { { id, title, season = true (a season's), months = { … }, words = {
{ "WORD", "clue" }, … } }, … }.
]]

local _ = require("gettext")

local W = {}

W.THEMES = {
    ---------------------------------------------------------------- seasons
    { id = "winter", title = _("Winter"), season = true, months = { 1, 2 }, words = {
        { "SNOWMAN", "Built in the yard with a carrot nose" }, { "MITTEN", "A glove without fingers" },
        { "ICICLE", "A spike of frozen drips under the eaves" }, { "SLEDGE", "Ride it down a snowy hill" },
        { "FROST", "White crystals on a cold morning" }, { "BLIZZARD", "A storm of wind and snow" },
        { "SCARF", "Wound round the neck against the cold" }, { "COCOA", "A hot chocolate drink" },
        { "FIRESIDE", "Where to sit warm on a winter night" }, { "SKATES", "Boots with blades for the ice" },
        { "IGLOO", "A house of snow blocks" }, { "FLURRY", "A light, brief fall of snow" },
        { "PENGUIN", "A bird in a dinner suit that can't fly" }, { "THAW", "When the ice begins to melt" },
        { "SNOWBALL", "Packed in the hands and thrown" }, { "SKIING", "Down the mountain on two long boards" },
        { "FIREWOOD", "Logs stacked for the hearth" }, { "BLANKET", "Pulled up to the chin in bed" },
        { "EARMUFFS", "Two warm pads on a band over the head" }, { "SLIPPERY", "How the path is under ice" },
        { "HIBERNATE", "Sleep the cold months away, as a bear does" }, { "EVERGREEN", "A tree that keeps its needles all year" },
        { "SHOVEL", "Clears the drive after a snowfall" }, { "FROZEN", "Turned to ice" },
        { "WOOLLY", "Like a thick jumper or a sheep" }, { "SNOWDRIFT", "A bank heaped up by the wind" },
        { "AVALANCHE", "A mountainside of snow sliding down" }, { "TOBOGGAN", "A long flat sled" },
    } },
    { id = "spring", title = _("Spring"), season = true, months = { 3, 4, 5 }, words = {
        { "BLOSSOM", "Flowers on a fruit tree" }, { "TULIP", "A cup-shaped flower from a bulb" },
        { "DAFFODIL", "A yellow trumpet of a flower" }, { "LAMB", "A young sheep" },
        { "RAINBOW", "An arc of colours after rain" }, { "PUDDLE", "Jump in it in your boots" },
        { "NEST", "Where birds lay their eggs" }, { "SEEDLING", "A young plant just sprouted" },
        { "BUTTERFLY", "It was a caterpillar once" }, { "BREEZE", "A gentle wind" },
        { "MEADOW", "A field of grass and wild flowers" }, { "SHOWER", "A short fall of rain" },
        { "TADPOLE", "A frog when it's young" }, { "BUD", "A flower before it opens" },
        { "CROCUS", "A small purple or yellow flower, one of the year's first" }, { "BLUEBELL", "A flower that carpets the woods in blue" },
        { "RAINCOAT", "Worn when the sky is grey" }, { "SPROUT", "To begin to grow from a seed" },
        { "CHICK", "It has just hatched" }, { "BUMBLEBEE", "A large furry buzzer among the flowers" },
        { "GARDENING", "Digging, sowing and weeding" }, { "PRIMROSE", "A pale yellow flower of banks and hedges" },
        { "ROBIN", "A small bird with a red breast" }, { "UMBRELLA", "Opened when the drops begin" },
        { "DUCKLING", "A young bird on the pond" }, { "EASTER", "A holiday with eggs and a bunny" },
        { "POLLEN", "Yellow dust that makes some people sneeze" }, { "MAYPOLE", "Danced around with ribbons" },
    } },
    { id = "summer", title = _("Summer"), season = true, months = { 6, 7, 8 }, words = {
        { "BEACH", "Sand by the sea" }, { "PICNIC", "A meal on a blanket outdoors" },
        { "SUNHAT", "Keeps the sun off your head" }, { "SANDAL", "An open shoe for hot days" },
        { "LEMONADE", "A cool drink of lemons and sugar" }, { "SEASHELL", "Found on the shore; hold it to your ear" },
        { "HOLIDAY", "Time away from work or school" }, { "BARBECUE", "Cooking over coals outdoors" },
        { "SUNSET", "When the sun goes down" }, { "CAMPING", "Sleeping in a tent" },
        { "FIREFLY", "An insect that glows at dusk" }, { "MELON", "A big, juicy fruit" },
        { "SURF", "Ride the waves on a board" }, { "HAMMOCK", "A swinging bed hung between trees" },
        { "SWIMMING", "Lengths in the pool" }, { "SUNSCREEN", "Lotion against a burn" },
        { "SORBET", "A frozen dessert of fruit and ice" }, { "VACATION", "A trip away while school is out" },
        { "POPSICLE", "Frozen juice on a stick" }, { "SUNBURN", "Red skin after too long outdoors" },
        { "SPRINKLER", "It waters the lawn and cools the children" }, { "HEATWAVE", "Days and days of very hot weather" },
        { "SANDY", "How your feet are after the shore" }, { "SAILBOAT", "It crosses the bay by wind" },
        { "CRICKETS", "They chirp in the grass at night" }, { "FESTIVAL", "Days of music in a field" },
        { "TRAVEL", "To go from place to place" }, { "WATERMELON", "A big green fruit, red and juicy inside" },
    } },
    { id = "autumn", title = _("Autumn"), season = true, months = { 9 }, words = {
        { "ACORN", "An oak tree's nut" }, { "HARVEST", "Gathering in the crops" },
        { "MAPLE", "A tree whose leaves turn red" }, { "SWEATER", "A warm knitted top" },
        { "CONKER", "A horse chestnut on a string" }, { "ORCHARD", "A field of fruit trees" },
        { "SQUIRREL", "It buries nuts for later" }, { "RAKE", "Gathers up fallen leaves" },
        { "CIDER", "A drink made from apples" }, { "FOGGY", "Misty and hard to see through" },
        { "BONFIRE", "A big fire outdoors" }, { "CHESTNUT", "Roasted on an open fire" },
        { "LEAVES", "They turn gold and fall" }, { "TWILIGHT", "The dim light after sunset" },
        { "SCARECROW", "A straw figure guarding the field" }, { "MUSHROOM", "It grows overnight in damp woods" },
        { "HAYSTACK", "A heap of dried grass in a field" }, { "CRISP", "How the air is on a cold bright morning" },
        { "GOLDEN", "The colour of the leaves in October" }, { "MIGRATE", "Fly south before the cold" },
        { "RUSTLE", "The sound of dry leaves underfoot" }, { "PUMPKIN", "A big orange squash" },
        { "HAZELNUT", "A small round nut in a hard brown shell" }, { "DRIZZLE", "Fine light rain" },
        { "CARDIGAN", "A knitted jacket with buttons" }, { "WINDFALL", "An apple blown off the tree" },
        { "OCTOBER", "The tenth month" }, { "MISTY", "How the valley looks at dawn" },
    } },
    { id = "halloween", title = _("Halloween"), season = true, months = { 10 }, words = {
        { "PUMPKIN", "Carved into a lantern" }, { "GHOST", "A spirit in a white sheet" },
        { "WITCH", "She flies on a broomstick" }, { "COSTUME", "What you dress up in" },
        { "CANDY", "Sweets for trick-or-treaters" }, { "SPIDER", "Eight legs and a web" },
        { "CAULDRON", "A witch's big pot" }, { "BROOM", "Sweeps the floor, or flies" },
        { "MUMMY", "Wrapped in bandages in a tomb" }, { "LANTERN", "A light to carry" },
        { "SKELETON", "All the bones of a body" }, { "OWL", "It hoots at night" },
        { "SPOOKY", "Eerie and a little frightening" }, { "BAT", "It hangs upside down to sleep" },
        { "VAMPIRE", "A count with fangs and a cape" }, { "ZOMBIE", "One of the walking dead" },
        { "HAUNTED", "How a house with a ghost is said to be" }, { "COBWEB", "A dusty net in a corner" },
        { "GOBLIN", "A small ugly creature of mischief" }, { "MONSTER", "A frightening creature under the bed" },
        { "WEREWOLF", "A man who changes at the full moon" }, { "TREAT", "The other choice to a trick" },
        { "MIDNIGHT", "Twelve at night" }, { "SCREAM", "A loud cry of fright" },
        { "POTION", "A magic drink" }, { "TOMBSTONE", "It marks a grave" },
        { "BROOMSTICK", "What a witch rides" }, { "CREEPY", "Giving you the shivers" },
    } },
    { id = "harvest", title = _("Harvest and Thanksgiving"), season = true, months = { 11 }, words = {
        { "TURKEY", "The big bird at the feast" }, { "GRAVY", "Sauce made from the roast's juices" },
        { "PIE", "Pastry with a filling" }, { "CORN", "Yellow kernels on a cob" },
        { "GRATEFUL", "Thankful" }, { "STUFFING", "Bread and herbs cooked in the bird" },
        { "FEAST", "A grand meal" }, { "CRANBERRY", "A tart red berry, made into sauce" },
        { "FAMILY", "Who comes home for the holiday" }, { "GOURD", "A hard-skinned fruit of the squash family" },
        { "PILGRIM", "A traveller on a long journey" }, { "POTATO", "Mashed, roasted or baked" },
        { "WREATH", "A ring of leaves on the door" }, { "HAYRIDE", "A trip on a wagon of straw" },
        { "THANKFUL", "Glad of what you have" }, { "PUMPKIN", "The orange squash in the favourite dessert" },
        { "APPLES", "Picked in the orchard for sauce" }, { "CASSEROLE", "A dish baked and served in the same pot" },
        { "MAYFLOWER", "The ship that reached Plymouth in 1620" }, { "NOVEMBER", "The eleventh month" },
        { "GATHERING", "A coming together of friends and relations" }, { "WISHBONE", "Two people pull it; one gets a wish" },
        { "BLESSING", "Words said before the meal" }, { "SQUASH", "Butternut or acorn, for one" },
        { "PECAN", "A nut baked in a pie" }, { "PARADE", "Floats and balloons down the avenue" },
        { "LEFTOVERS", "Tomorrow's sandwiches" }, { "CORNBREAD", "A golden loaf made from maize meal" },
    } },
    { id = "holidays", title = _("Winter holidays"), season = true, months = { 12 }, words = {
        { "SNOWFLAKE", "No two are the same" }, { "REINDEER", "They pull the sleigh" },
        { "CANDLE", "A wax light with a wick" }, { "PRESENT", "A gift, wrapped" },
        { "TINSEL", "Glittering strands on the tree" }, { "CAROL", "A song sung at the door" },
        { "STOCKING", "Hung up to be filled" }, { "SLEIGH", "A sledge pulled by animals" },
        { "COOKIE", "Left out with a glass of milk" }, { "LIGHTS", "Strung along the eaves" },
        { "ORNAMENT", "Hung on the branches" }, { "GINGER", "The spice in the biscuit men" },
        { "MISTLETOE", "Kiss beneath it" }, { "MITTENS", "Gloves without fingers" },
        { "FIREPLACE", "Where the stockings are hung" }, { "SNOWMAN", "He has coal for eyes" },
        { "CHIMNEY", "The way down to the hearth" }, { "GIFT", "Something wrapped and given" },
        { "RIBBON", "Tied in a bow round a parcel" }, { "WREATH", "A ring of greenery on the door" },
        { "MENORAH", "A lamp with eight lights and a ninth to light them" }, { "ANGEL", "A winged figure at the top of the tree" },
        { "CRACKER", "Pulled at the table with a bang" }, { "NUTCRACKER", "A wooden soldier, and a ballet" },
        { "HOLLY", "Prickly leaves and red berries" }, { "WRAPPING", "Bright paper round a present" },
        { "TOGETHER", "How families like to be at this time of year" }, { "PUDDING", "Brought to the table in flames" },
    } },
    ---------------------------------------------------------------- categories
    { id = "animals", title = _("Animals"), words = {
        { "GIRAFFE", "The tallest animal" }, { "ELEPHANT", "It never forgets, they say" },
        { "PANDA", "A black and white bear that eats bamboo" }, { "TIGER", "A big striped cat" },
        { "KANGAROO", "It carries its young in a pouch" }, { "OTTER", "It floats on its back holding hands" },
        { "BADGER", "A striped digger of setts" }, { "HEDGEHOG", "It rolls into a prickly ball" },
        { "ZEBRA", "A striped horse of Africa" }, { "MONKEY", "It swings through the trees" },
        { "CAMEL", "It crosses the desert with a hump" }, { "BEAVER", "It builds dams" },
        { "RABBIT", "Long ears and a fluffy tail" }, { "WOLF", "It howls at the moon" },
        { "LION", "A big cat with a mane" }, { "PENGUIN", "A black and white bird of the far south" },
        { "DOLPHIN", "A clever leaping sea mammal" }, { "KOALA", "It sleeps in a eucalyptus tree" },
        { "CROCODILE", "A long reptile with a great many teeth" }, { "OSTRICH", "The biggest bird, and a fast runner" },
        { "HAMSTER", "A small pet that runs in a wheel" }, { "GORILLA", "The largest of the apes" },
        { "PARROT", "A bright bird that can copy speech" }, { "LEOPARD", "A spotted big cat" },
        { "SQUIRREL", "It buries nuts and has a bushy tail" }, { "TORTOISE", "Slow and steady under a shell" },
        { "RACCOON", "A masked visitor to the bins" }, { "FLAMINGO", "A pink bird that stands on one leg" },
    } },
    { id = "food", title = _("Food and cooking"), words = {
        { "PANCAKE", "Flipped in the pan" }, { "NOODLE", "A long strip of pasta" },
        { "CHEESE", "Made from milk; cheddar is one" }, { "BREAD", "Baked from flour and yeast" },
        { "OMELETTE", "Eggs beaten and folded in the pan" }, { "PIZZA", "A flat bread with toppings" },
        { "SOUP", "Eaten with a spoon from a bowl" }, { "MUFFIN", "A small cake baked in a cup" },
        { "CURRY", "A spiced dish, often with rice" }, { "WAFFLE", "A batter cake with a grid" },
        { "SALAD", "Leaves and vegetables, raw" }, { "BUTTER", "Spread on toast" },
        { "GARLIC", "A bulb that keeps vampires away" }, { "HONEY", "Made by bees" },
        { "SANDWICH", "A filling between two slices" }, { "SPAGHETTI", "Long thin pasta" },
        { "BISCUIT", "Dunked in tea" }, { "PEPPER", "Ground from a mill beside the salt" },
        { "VANILLA", "The flavour of plain ice cream" }, { "YOGHURT", "Milk gone thick and tangy" },
        { "MUSTARD", "A hot yellow paste for sausages" }, { "RECIPE", "A list of ingredients and what to do with them" },
        { "SIMMER", "To cook just below a boil" }, { "PASTRY", "A pie's crust" },
        { "TOMATO", "A red fruit that goes in salads" }, { "SAUSAGE", "A banger" },
        { "WHISK", "It beats eggs" }, { "CINNAMON", "A brown spice from tree bark" },
    } },
    { id = "space", title = _("Space"), words = {
        { "PLANET", "Earth is one" }, { "COMET", "An icy visitor with a tail" },
        { "GALAXY", "The Milky Way is one" }, { "ROCKET", "It launches to orbit" },
        { "ORBIT", "The path round a planet or star" }, { "ASTEROID", "A rocky body; many lie between Mars and Jupiter" },
        { "SATURN", "The planet with the famous rings" }, { "NEBULA", "A cloud of gas and dust in space" },
        { "ECLIPSE", "When the Moon hides the Sun" }, { "METEOR", "A shooting star" },
        { "LUNAR", "Of the Moon" }, { "ASTRONAUT", "A traveller in space" },
        { "CRATER", "A hollow left by an impact" }, { "TELESCOPE", "It brings the stars closer" },
        { "MOON", "It circles the Earth every month" }, { "JUPITER", "The largest planet" },
        { "MARS", "The red planet" }, { "GRAVITY", "What holds your feet to the ground" },
        { "STARLIGHT", "What reaches us from distant suns" }, { "SATELLITE", "Something that circles a planet" },
        { "VENUS", "The evening star" }, { "SPACESUIT", "Worn for a walk outside the station" },
        { "LAUNCH", "The moment a rocket leaves the pad" }, { "NEPTUNE", "The farthest planet from the Sun" },
        { "COSMOS", "All of space and everything in it" }, { "MERCURY", "The planet nearest the Sun" },
        { "SHUTTLE", "A craft that went up and came back to fly again" }, { "UNIVERSE", "Everything there is" },
    } },
    { id = "ocean", title = _("The ocean"), words = {
        { "DOLPHIN", "A clever, playful sea mammal" }, { "CORAL", "Reefs are built of it" },
        { "WHALE", "The largest animal there has been" }, { "OCTOPUS", "Eight arms and three hearts" },
        { "SEAWEED", "Plants that grow in the sea" }, { "TIDE", "The sea's rise and fall" },
        { "SHARK", "A fish with rows of teeth" }, { "STARFISH", "A star-shaped creature of the shore" },
        { "LIGHTHOUSE", "Its beam warns ships of rocks" }, { "OYSTER", "It may hold a pearl" },
        { "ANCHOR", "It holds a ship in place" }, { "JELLYFISH", "It drifts and stings" },
        { "CRAB", "It walks sideways" }, { "WAVE", "It breaks on the shore" },
        { "SEAHORSE", "A small fish with a curled tail that swims upright" }, { "LOBSTER", "A big-clawed shellfish" },
        { "SEAGULL", "A noisy white bird of the harbour" }, { "SUBMARINE", "A ship that goes under the water" },
        { "CURRENT", "A river within the sea" }, { "MERMAID", "Half woman, half fish" },
        { "PLANKTON", "Tiny drifting life that whales eat" }, { "PELICAN", "A bird with a pouch under its beak" },
        { "SAILOR", "One of a ship's crew" }, { "ISLAND", "Land with water all round" },
        { "HARBOUR", "Where ships shelter" }, { "TURTLE", "A swimmer with flippers and a shell" },
        { "SQUID", "Ten arms and a cloud of ink" }, { "REEF", "A ridge of coral or rock near the surface" },
    } },
    { id = "weather", title = _("Weather"), words = {
        { "THUNDER", "The rumble after lightning" }, { "RAINBOW", "Colours across the sky after rain" },
        { "DRIZZLE", "Light, fine rain" }, { "TORNADO", "A spinning funnel of wind" },
        { "SUNSHINE", "Light from a clear sky" }, { "HAIL", "Balls of ice from the sky" },
        { "CLOUDY", "Grey overhead" }, { "BREEZE", "A gentle wind" },
        { "FORECAST", "What the weather will do" }, { "MONSOON", "A season of heavy rain" },
        { "FOG", "A cloud at ground level" }, { "HUMID", "Damp and close" },
        { "SLEET", "Rain and snow together" }, { "GALE", "A very strong wind" },
        { "LIGHTNING", "A flash in a storm" }, { "RAINDROP", "One falling bead of water" },
        { "HURRICANE", "A great tropical storm with an eye" }, { "SNOWFALL", "What turns the town white overnight" },
        { "FROSTY", "Cold enough to whiten the grass" }, { "OVERCAST", "Grey from one side of the sky to the other" },
        { "DOWNPOUR", "A sudden heavy rain" }, { "BLUSTERY", "Windy in gusts" },
        { "CLIMATE", "What a place's skies do over many years" }, { "MISTY", "Thinly veiled in tiny droplets" },
        { "DROUGHT", "A long time without rain" }, { "SHOWERS", "Short spells of rain" },
        { "WINDY", "Good for flying a kite" }, { "BAROMETER", "It measures the air's pressure" },
    } },
    { id = "garden", title = _("The garden"), words = {
        { "TROWEL", "A small spade for planting" }, { "COMPOST", "Old peelings turned to soil" },
        { "ROSE", "A flower with thorns" }, { "HEDGE", "A wall of bushes" },
        { "SHED", "Where the tools are kept" }, { "WORM", "It turns the soil" },
        { "DAISY", "A small white flower with a yellow eye" }, { "SPADE", "For digging" },
        { "SUNFLOWER", "It turns to face the sun" }, { "LAVENDER", "A purple, scented herb" },
        { "BEETLE", "An insect with hard wing cases" }, { "POND", "Frogs live in it" },
        { "BIRDBATH", "A bowl of water for birds" }, { "WEEDS", "Plants where you don't want them" },
        { "RAKE", "It gathers the leaves into a heap" }, { "GREENHOUSE", "A glass room for tender plants" },
        { "TULIP", "A spring flower grown from a bulb" }, { "LAWN", "Mown grass" },
        { "PRUNE", "To cut back a bush" }, { "SEEDS", "Sown in rows in spring" },
        { "WATERING", "What the can is for" }, { "BUTTERFLY", "A visitor with painted wings" },
        { "TOMATO", "It ripens red on a cane" }, { "PATIO", "A paved place for a table and chairs" },
        { "ORCHARD", "Where fruit trees grow" }, { "LADYBIRD", "A red beetle with black spots" },
        { "BLOSSOM", "Petals on the apple tree" }, { "GNOME", "A small bearded figure by the pond" },
    } },
    { id = "music", title = _("Music"), words = {
        { "PIANO", "Black and white keys" }, { "GUITAR", "Strummed, six strings" },
        { "VIOLIN", "Played with a bow under the chin" }, { "DRUMS", "Beaten to keep the rhythm" },
        { "MELODY", "A tune" }, { "CHORUS", "The part that's sung again" },
        { "TRUMPET", "A brass horn with three valves" }, { "RHYTHM", "The beat of a piece" },
        { "ORCHESTRA", "A large group of players" }, { "HARMONY", "Notes sung together that sound well" },
        { "FLUTE", "Played sideways, by blowing across it" }, { "LYRICS", "The words of a song" },
        { "TEMPO", "How fast the music goes" }, { "CELLO", "A large string instrument played seated" },
        { "CLARINET", "A black woodwind with a single reed" }, { "CONCERT", "A performance for an audience" },
        { "OPERA", "A play that is sung" }, { "SAXOPHONE", "A curved brass-coloured reed instrument of jazz" },
        { "COMPOSER", "The person who writes the score" }, { "SYMPHONY", "A long work for a full orchestra" },
        { "BALLAD", "A slow song that tells a story" }, { "CHOIR", "A group of singers" },
        { "KEYBOARD", "Black and white, under the fingers" }, { "BANJO", "A round-bodied string instrument, plucked" },
        { "DUET", "A piece for two" }, { "SOPRANO", "The highest singing voice" },
        { "TUNE", "What you hum" }, { "ENCORE", "One more, called for at the end" },
    } },
    { id = "sports", title = _("Sports and games"), words = {
        { "TENNIS", "Played with rackets over a net" }, { "SOCCER", "Football, to some" },
        { "CHESS", "A game of kings and pawns" }, { "GOAL", "Score one" },
        { "MARATHON", "A run of about 26 miles" }, { "REFEREE", "Blows the whistle" },
        { "CRICKET", "A game with bats, wickets and a ball" }, { "SKIING", "Down the slopes on two boards" },
        { "HOCKEY", "Played with sticks, on ice or grass" }, { "MEDAL", "Won for first, second or third" },
        { "GOLF", "A ball, a club and eighteen holes" }, { "CYCLING", "Racing on two wheels" },
        { "ROWING", "Oars on the water" }, { "TROPHY", "A cup for the winner" },
        { "BASEBALL", "Nine innings with a bat and a diamond" }, { "SWIMMING", "Racing in lanes of water" },
        { "RUGBY", "Fifteen a side and an oval ball" }, { "BOXING", "Fought in a ring with gloves" },
        { "ARCHERY", "Bow, arrow and target" }, { "STADIUM", "Where the crowd sits round the pitch" },
        { "VOLLEYBALL", "Hit over a high net with the hands" }, { "CHAMPION", "The winner of them all" },
        { "RACKET", "Held to hit a shuttlecock" }, { "SPRINT", "A short race at full speed" },
        { "UMPIRE", "The judge at the wicket or the net" }, { "KARATE", "A martial art with coloured belts" },
        { "SURFING", "Standing on a board on a wave" }, { "DOMINOES", "Tiles with spots, laid end to end" },
    } },
    { id = "travel", title = _("Travel"), words = {
        { "PASSPORT", "Shown at the border" }, { "SUITCASE", "Packed for a trip" },
        { "TICKET", "Your seat on the train" }, { "AIRPORT", "Where planes take off" },
        { "MAP", "Shows you the way" }, { "COMPASS", "Its needle points north" },
        { "JOURNEY", "A trip from one place to another" }, { "HOTEL", "Rooms for travellers" },
        { "POSTCARD", "Sent home with a picture" }, { "VOYAGE", "A long journey by sea" },
        { "RAILWAY", "Tracks for trains" }, { "CAMERA", "For holiday pictures" },
        { "LUGGAGE", "Bags for a journey" }, { "SOUVENIR", "Something brought back to remember" },
        { "BACKPACK", "A bag carried on both shoulders" }, { "FERRY", "A boat that carries cars across" },
        { "TOURIST", "A visitor seeing the sights" }, { "CUSTOMS", "Where bags are checked at the border" },
        { "HOSTEL", "A cheap place to stay, with shared rooms" }, { "GUIDEBOOK", "It tells you what to see and where to eat" },
        { "ISLAND", "Reached only by boat or plane" }, { "CRUISE", "A holiday on a ship" },
        { "BEACH", "Where to lie with a book by the sea" }, { "BORDER", "The line between two countries" },
        { "ADVENTURE", "An exciting trip into the unknown" }, { "MOUNTAIN", "Higher than a hill" },
        { "TIMETABLE", "It lists when the trains leave" }, { "EXPLORE", "To go and see what's there" },
    } },
    { id = "words", title = _("Books and reading"), words = {
        { "NOVEL", "A long story in a book" }, { "CHAPTER", "A part of a book" },
        { "AUTHOR", "Who wrote it" }, { "LIBRARY", "Where to borrow books" },
        { "POETRY", "Verse" }, { "BOOKMARK", "Keeps your place" },
        { "HERO", "The story's brave one" }, { "VILLAIN", "The story's bad one" },
        { "MYSTERY", "A whodunnit" }, { "SEQUEL", "The next book in the story" },
        { "FABLE", "A short tale with a moral" }, { "PLOT", "What happens in the story" },
        { "LEGEND", "An old story, perhaps true" }, { "SHELF", "Where the books stand" },
        { "PAGE", "One side of a leaf" }, { "STORY", "A tale" },
        { "POEM", "Verse, sometimes rhyming" }, { "READER", "You, just now" },
        { "WRITER", "One who puts pen to paper" }, { "FICTION", "Made-up stories" },
        { "BIOGRAPHY", "The story of a real person's life" }, { "DICTIONARY", "Where to look up a meaning" },
        { "LIBRARIAN", "The keeper of the lending desk" }, { "CHARACTER", "A person in a novel" },
        { "BOOKSHOP", "Where to buy your next read" }, { "PARAGRAPH", "A block of sentences" },
        { "RHYME", "Cat and hat, for one" }, { "ENDING", "Happy, one hopes" },
    } },
}

--- A theme by its id.
function W.byId(id)
    for _i, t in ipairs(W.THEMES) do if t.id == id then return t end end
end

--- The season's theme for a month (1–12).
function W.season(month)
    for _i, t in ipairs(W.THEMES) do
        if t.season then
            for _j, m in ipairs(t.months) do if m == month then return t end end
        end
    end
end

--- The themes that aren't seasons.
function W.categories()
    local out = {}
    for _i, t in ipairs(W.THEMES) do if not t.season then out[#out + 1] = t end end
    return out
end

--- A theme's words as entries: { { word, clue } }.
function W.entries(theme)
    local out, has = {}, {}
    for _i, pair in ipairs(theme and theme.words or {}) do
        if not has[pair[1]] then
            has[pair[1]] = true
            out[#out + 1] = { word = pair[1], clue = pair[2] }
        end
    end
    return out
end

---------------------------------------------------------------- the dictionary

-- Two lists of English words, each with a definition for its clue, in
-- data/games/ (built by tools/gzreader/build-game-dictionary.py from Open
-- English WordNet; see data/games/NOTICE.md): "easy" everyday words, "hard"
-- less common ones. Not in GZreader's packages: downloaded from its site the
-- first time they're wanted (gzreader_assets.lua "game-words"). A line is "WORD<tab>Clue". They are never loaded whole:
-- a set's words are read from places in the file its seed chooses.
W.LEVELS = { "easy", "hard" }

function W.dictionaryPath(level)
    if level ~= "easy" and level ~= "hard" then return nil end
    local name = "dictionary_" .. level .. "_en.txt"
    if W.dir then return W.dir .. "/" .. name end
    return require("gzreader_assets").path("game-words", name)
end

--- `count` different words from a level's list, chosen by `pick` (pick(n)
--- gives 1..n): { { word, clue } }. nil, why when the list can't be read.
function W.dictionary(level, count, pick)
    local path = W.dictionaryPath(level)
    if not path then return nil, "no such list" end
    local f = io.open(path, "rb")
    if not f then return nil, "the word list is missing" end
    local size = f:seek("end")
    if not size or size < 16 then f:close(); return nil, "the word list is empty" end
    local out, has, tries = {}, {}, 0
    while #out < count and tries < count * 8 do
        tries = tries + 1
        -- (the line after the one a place falls in; the file's first when that was its last)
        f:seek("set", pick(size) - 1)
        f:read("*l")
        local line = f:read("*l")
        if not line then f:seek("set", 0); line = f:read("*l") end
        local word, clue = (line or ""):match("^([A-Z]+)\t(.+)$")
        if word and not has[word] then
            has[word] = true
            out[#out + 1] = { word = word, clue = clue }
        end
    end
    f:close()
    if #out < 4 then return nil, "the word list is too short" end
    return out
end

return W
