The **Recipes** tab shows the recipes from your [Mealie](https://mealie.io): search them, pick a category, and read one while you cook. It's optional, and not on the Kindle 2 and DX (no Wi‑Fi).

## Turning it on

1. Connect in **Settings → Accounts and services → Recipes** (below).
2. Tick **Recipes tab** there.

## Connecting

GZreader keeps an API token, never your password.

### With an API token

In Mealie, your profile → **API tokens** → **Generate**. Then **Connect with QR code** (paste the address and token on your phone) or **Connect by typing**.

### With single sign-on

If Mealie signs you in through an identity provider: **Connect with QR code**, type Mealie's address, leave the token empty and press **Sign in with single sign-on**. Sign in as usual on your phone.

Allow this as a redirect for Mealie's client at your provider (the same one Grimmory uses):

    https://9retirement6irk.github.io/GZreader/oauth2-callback

You need a recent Mealie for this; an older one says so.

## What the tab shows

In the Bookshelf view the tab is a **recipe box**: your categories are the dividers along the top, the recipes are cards with their name and time, and **Search** is the label on the front. The other views show a list.

## Reading a recipe

A recipe opens as an index card: what it makes and how long it takes, the **ingredients**, the numbered **steps** and the notes. Tap an ingredient to cross it off. A long recipe continues on the next card: swipe or use the page keys. A recipe that has a picture in Mealie shows it on its first card (in colour on colour screens); the picture is kept with the recipe, so it's there without Wi‑Fi too.

## Adding a recipe

**+ New recipe** on the box (or **New recipe** in the list):

- **Write it here**: its name, ingredients and steps, one a line. A line ending in a colon starts a section.
- **Draw it** (touch screens): write the recipe on the Notes tab's **Recipe** template (name, serves, prep and cook times, ingredients, method, notes) and tap **Done**. Mealie's **Import with AI** reads it and makes the recipe; the page becomes its picture, and each page is attached to it as **Drawing**. It needs Mealie's AI set up (GZreader tells you if it isn't). If Mealie can't read it or can't be reached, the drawing is kept: **Try again**, **Change the drawing**, or **Later** (New recipe then offers to send it). Check what the AI read in Mealie.
- **Import it** (with Notes signed in to Memos): choose a note from the Notes tab. Mealie's **Import with AI** reads its text, its drawings and pictures, and its PDFs, so a recipe you wrote, drew or marked up on a PDF all work (a marked-up PDF's pages go with your ink on them). The note's drawings and PDFs are attached to the new recipe. It needs Mealie's AI set up, and a Mealie recent enough to have Import with AI. The list is the notes kept on the device: open the Notes tab first to fetch new ones.
- **From a web address**: Mealie reads the recipe from that page.

Change or delete recipes in Mealie.

## Without Wi‑Fi in the kitchen

Every recipe you've opened is kept on the device, so it opens again without Wi‑Fi.
