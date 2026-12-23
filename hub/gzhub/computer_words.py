"""Category Rush's practice deck. A blank is a category the computer misses."""
from .tables_categoryrush import CATEGORIES

BANK = {
    "A boy's name": "Adam Ben Carlos Dan Eric Frank Glenn Henry Ian John Kevin Leon Mike Noah Otto Paul Robert Steve Tom Will",
    "A girl's name": "Amy Bea Chloe Dee Eve Fran Grace Helen Ivy Jill Kim Lily Mia Nina Olive Pam Rose Sara Tess Wendy",
    "A country": "Argentina Brazil Canada Denmark Egypt France Germany Haiti Italy Japan Kenya Laos Malta Norway Oman Peru Romania Spain Turkey",
    "A town or city": "Austin Brussels Cairo Dublin Edinburgh Florence Glasgow Hanoi Istanbul Jakarta Kyiv Lisbon Madrid Naples Oslo Prague Rome Sydney Tokyo Warsaw",
    "A job": "Artist Baker Cleaner Dancer Engineer Farmer Gardener Hairdresser Inspector Judge Librarian Musician Nurse Optician Pilot Reporter Sailor Teacher Writer",
    "An animal": "Ant Bear Cat Deer Elephant Fox Goat Horse Iguana Jaguar Koala Lion Mouse Newt Otter Pig Rabbit Seal Tiger Wolf",
    "A bird": "Albatross Blackbird Crow Duck Eagle Finch Goose Heron Ibis Jay Kingfisher Lark Magpie Nightingale Owl Parrot Robin Swan Turkey Wren",
    "A fruit": "Apple Banana Cherry Date Fig Grape Kiwi Lemon Mango Nectarine Orange Plum Raspberry Strawberry Tangerine Watermelon",
    "A vegetable": "Asparagus Beet Carrot Eggplant Garlic Kale Lettuce Maize Onion Pea Radish Spinach Turnip",
    "A sport": "Archery Boxing Cricket Diving Fencing Golf Hockey Judo Karate Lacrosse Polo Rowing Swimming Tennis Wrestling",
    "A drink": "Ale Beer Coffee Espresso Gin Juice Lemonade Milk Punch Soda Tea Water",
    "Something in a kitchen": "Apron Bowl Cup Dish Fork Glass Kettle Ladle Mug Oven Plate Refrigerator Spoon Toaster Whisk",
    "A tree": "Ash Birch Cedar Elm Fir Hawthorn Juniper Laurel Maple Oak Pine Redwood Spruce Willow",
    "A musical instrument": "Accordion Bass Cello Drum Flute Guitar Harp Keyboard Lute Mandolin Oboe Piano Saxophone Trumpet",
    "Something you wear": "Apron Boots Coat Dress Gloves Hat Jacket Kimono Mittens Necklace Overalls Pants Ring Scarf Tie Watch",
}
DECK = [CATEGORIES.index(title) for title in BANK]


def answers(letter, cats):
    return [next((w for w in BANK[CATEGORIES[c]].split() if w.startswith(letter)), None) for c in cats]
