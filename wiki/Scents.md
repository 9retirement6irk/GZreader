**Scents** lives in the [House tab](House): the perfumes you wear and your
home's fragrance, from the same [Home Assistant](https://www.home-assistant.io)
to-do lists and suggestions as the
[Fragrance Cards](https://github.com/9retirement6irk/homeassistant_cards)
dashboard cards. It needs an **administrator's** token (the one that brings
the rooms).

In the House tab's hallway it's a plate beside the rooms' (in the other
views, a **Scents** row after the rooms), saying the home first: what's
diffusing or warming now (or the first room's pick), how many home scents
are running low, then what you're wearing today (or today's pick). Tap it to open
Scents. It shows only with a Home Assistant that has the **Fragrance
Cards** installed (from the Marketplace, or `fragrance-cards.js` copied into
its `www` folder) and something for it in its lists, and **Settings →
Accounts and services → House → Scents** turns it off. Take the cards off
Home Assistant and the plate goes, with what the Kindle kept of it.

## What Home Assistant needs

- **To-do lists**, one item per scent, with `Key: value` lines in its
  description. A list is your **perfumes** when its name has "fragrance",
  "perfume" or "cologne" in it; **Pura pods**, **Scentsy bars** or
  **candles** when it has "pura", "scentsy" or "candle".
  - A perfume: `Brand`, `Type`, `Size`, `Stars: 4/5`, `Last used:
    2026-11-21`, `Inspired by` (what it's a dupe of), and Parfumo's lines
    (`Parfumo`, `Image`, `Accords`, `Notes`, `Parfumo score`, `Longevity`,
    `Sillage`, `Season votes`, `Occasion votes`), which the
    [Parfumo integration](https://github.com/9retirement6irk/homeassistant_integrations)
    fills in.
  - A home scent: `Category`, `Pods` / `Bars` / `Candles` (how many),
    `Pod level: 60%` (the open pod), `Car refills`, `Stars`, `Notes`,
    `Feels`, `Last used`.
- **What to wear**: `input_text.wear_suggestion_day` and
  `_evening` ("Name (93) — why"), `input_text.wear_scores` (the
  runner-ups), `input_button.refresh_wear_suggestion` (New pick).
- **Each room's scent**: `input_text.scent_suggestion_<room>` ("Pura:
  slot 1 Name, medium (80) — why", "Scentsy: Name (90) — …", "Candle: Name
  (88) — …"), `input_text.scent_scores_<room>`, and the room's
  `select.<room>_diffuser_fragrance` (a Pura), `input_select.<room>_scentsy_bar`,
  the Scentsy switches in the Pura's area and a candle warmer lamp
  (`light.…candle_warmer…`). `input_text.scent_suggestion_whole_home` is the
  line across the top, `input_button.refresh_scent_suggestions` New picks.
- **Scripts** it uses when Home Assistant has them:
  `script.fragrance_feedback` (Wearing it, 👍, 👎),
  `script.scent_feedback` (a room's 👍 / 👎) and
  `script.scent_apply_suggestion` (Start it). Without them, Wearing it
  writes `Last used` itself and Start it does the pick's own steps; the
  votes need the scripts.

## The pages

Two tabs across the top keep the home's fragrance apart from what you wear:
a switch with **Personal** (Wear and Shelf) and **Home** (Rooms and Stock),
the chosen half in black. Tap the other half to change tabs; it opens where
you left it. Under the switch are the chosen tab's pages (only the ones
there's something for), and a swipe left or right turns pages within the tab.

- **Rooms**, under Home (Scents opens here): the whole home's line, then a card for each
  room, as many to a page as fit (two across on a big screen): its name and
  what's on in it, its Pura's two pods with Pura's own picture of each and
  how much is left (in the pod's colour on a colour Kindle; a tap starts a
  pod, or stops the running one), its Scentsy warmer (a tap switches the
  warmers) and candle lamp standing on a shelf, and today's pick on a note
  across the card with **Start it** and **👍** / **👎**. **New picks** asks
  Home Assistant for new ones (two taps).
- **Stock**: the Pura pods, Scentsy bars and candles as a chest of drawers;
  a **Running low** slip pinned on top (less than ¾ of a pod or bar left);
  the drawer's families as tabs; each scent with **−** count **+**. A tap on
  a name opens its card (a Pura pod with Pura's picture once a diffuser
  has held it): notes, how it feels, the open pod's level, its stars and
  **Used one up** (two taps: the count goes down, the open pod starts at
  100%, and the last one is checked off the list). **+ Add** adds a scent to
  the drawer that's open.
- **Wear**: today's and tonight's bottles on a tray under a mirror, and a
  card for each: name, brand, what it's a dupe of, its main accords, how
  long it lasts, why it was picked, its stars, **Wearing it**, **👍** /
  **👎**. Tonight's pick shows only when it was picked today. Under the
  cards, **Also good**: the runner-ups standing on a shelf with their
  pictures and scores (two taps wears one). **New pick** asks Home
  Assistant for another (two taps).
- **Shelf**: your bottles in a glass cabinet, with Parfumo's picture once
  it's on the Kindle (it's fetched from Home Assistant the first time) and a
  drawn bottle until then. The main accords are tabs along the base, then
  **Finished** (bottles checked off the list). **Search** looks through
  names, brands, dupes, notes and accords. A bottle opens its card: notes,
  your own seasons and rule, Parfumo's score, longevity and sillage, the
  season votes and occasions, **Wearing it**, **👍 More like it**, **👎 Less**
  and **Finished it** (two taps), or **Back on the shelf**.

A change shows at once and goes to Home Assistant; Scents asks again a
couple of seconds later (scripts take a moment). The top right says when it
last heard from Home Assistant; a tap there asks again. A swipe left or
right turns the page, a swipe down (or **‹ House**, or Back) closes it; on a
Kindle with keys the 5-way moves over what can be pressed and Press presses
it.

Only what changes is written into a to-do item: the other lines of its
description stay as they were. On a colour Kindle the cabinet is wood and
the drawn bottles and accord tabs are in the accord's colour.

## Privacy

Scents asks Home Assistant with the House tab's token, for one small answer
rendered by Home Assistant's templates and the scent lists. The pictures
come from Home Assistant's own address (`/local/…`) or the address on the
item's `Image:` line (Parfumo's), and a Pura pod's from the address its
diffuser's sensor gives (Pura's shop). The last answer and the pictures are kept on the
Kindle (`cache/gzreader-scents.json`, `cache/gzreader-scents/`) and nothing
of them is written to the log.
