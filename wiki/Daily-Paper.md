The **daily paper** is a small newspaper GZreader makes for you each morning from news feeds you choose. It's fetched over Wi‑Fi and kept on the device, so you can read it all day offline. It's off until you turn it on.

## Turning it on

**Settings → Home and tabs → Daily paper**, and tick **Daily paper**. A folded newspaper appears on Home's bookshelf. Tap it to see the front page, and again to open it.

**Read the paper** and **Fetch now** are at the top. Below them, **Feeds** holds sources and browser setup, **Stories** holds story order, whole stories, AI and pictures, and **Reading** holds type, calendar events and weather.

<img src="https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/daily-settings.png" alt="Daily paper settings on a Scribe with the hub making the paper" width="280">
<img src="https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/daily-stories.png" alt="Stories with the household order and whole stories greyed out" width="280">

After check-in, **Made on hub** means the [device hub](#made-on-the-hub) chooses the built-in feeds. That option is grey, as are **Story order** if the household sets it and **Whole stories** if the hub turns it off. You can still add personal feeds. Your Kindle keeps your own choices for when it makes the paper itself.

Open **Home and tabs** inside Daily paper to choose where the paper appears. **Headlines as a row on Home** adds a strip of headlines above your books.

**Paper tab** gives the paper its own tab in the tab bar (also in Settings → Home and tabs → Tab bar → Tabs → Paper, and on the setup guide's tabs page). In its tab the paper sits between the status bar and the tab bar like the other tabs, with no **✕**: tap another tab to leave it. From Home's bookshelf or the quick panel it still opens over the whole screen. If the paper is off, the tab asks whether to turn it on.

## Reading it

The paper opens laid out as a newspaper: the lead story across the top and the others in columns.

- **Turn pages**: swipe, use the page keys, or tap the arrow at the foot.
- **Open a story**: tap it. Scroll with your finger or the page keys. **QR code** shows the story's link for your phone.
- **Aa** changes the type: its size, typeface and line spacing. The paper's pages and its stories share one setting, so Aa on either opens the same menu and a change shows in both (the pages grow with the size only so far, so the columns still work). The same is in Settings → Daily paper → **Type**.
- **✕** (top right, in a box like a story's) closes the paper.
- **Refresh** (top left) fetches it again.
- **Home** (on Kindles with a Home key) goes straight back to Home.

The paper also has:

- **Whole stories**: when a feed only has a sentence or two, GZreader fetches the full story with the paper.
- **Pictures** for the stories (in colour on colour Kindles).
- **Weather**: today and the next two days, from your Home Assistant or Open‑Meteo.
- **Today's events** from your [calendar](Calendar).

**Story order**: mixed with good news first (the usual), mixed, newest first, by section, or chosen by the AI. With a [Device hub](#made-on-the-hub), the household can set one order for everyone; Story order then says **set on the hub**.

## The AI edition

With an [AI key](Setup-Page-and-Connections#ai), tick **Stories → AI edition**: each story gets a short summary written by your AI service, and the paper becomes pages of articles. The AI also puts the stories in order, good news first. Each story's headline and text are sent to your AI service; summaries can be wrong. Not on Kindles without Wi‑Fi.

## With keys

On keyboard Kindles each story has a letter (Q, W, E…). **F** fetches again, **Aa** sets the type, **Back** closes. The 5-way moves a frame around the page.

## Puzzles

The paper's words are a theme on the [game board](Game-Board): start a crossword, word search or scramble and choose **Today's paper**. The clues are the headlines the words came from.

## When it's fetched

Once a day, the first time you see Home after 5 in the morning. With Wi‑Fi on **Auto**, GZreader turns it on for this and off again. On **Off**, press refresh yourself. If the feeds can't be reached, yesterday's paper stays. Fetching it can take a few minutes on an older Kindle; your notes, books and everything else go on loading meanwhile.

## Made on the hub

With a [Device hub](Device-Hub), the hub makes the paper and the Kindle downloads it, ready to read. Update both the hub and the Kindle to use it.

- **Faster**: the hub fetches the feeds, the whole stories and their pictures. Each is fetched once for everyone at home and kept a while, so a second Kindle's paper takes seconds. Between 4 and 5 in the morning (your time) the hub gets it ready ahead.
- **Pictures for your screen**: when a feed offers a picture in several sizes, the hub picks the one that fits your Kindle.
- **AI edition, cheaper**: with the [hub's AI](Device-Hub#ai-one-key-for-the-household) on, the hub writes the summaries and the order. A story's summary is written once, whoever's paper it's in, and kept four days. With pictures on, the AI opens the paper with a story that has a photo. With the hub's AI off, your Kindle writes the summaries with its own key as before.
- **Your choice of feeds**: the Kindle sends readable feed URLs (including personal ones) when it asks an enabled hub for an edition, not during routine check-in.

If the hub can't be reached or can't make it, the Kindle makes the paper itself, as below.

**Sections, your own**: on your page (Users, then your name) → **Daily paper** → **Sections**, turn any section off to leave it out of your paper, made on the hub or by your Kindle: GZreader's own (World, Technology…) and the household's. A manager can do it for anyone. Your Kindle takes the change at its next check-in; Settings → Daily paper → Feeds marks the feeds of a section that's off. Which of GZreader's feeds your Kindle ticks is folded under **GZreader's feeds on your Kindle**; they count only for a paper your Kindle makes itself.

**Preview it on the hub**: on your page (Users, then your name) → **Daily paper** → **Preview your paper**: today's paper as the hub makes it, laid out as a newspaper page with its pictures. A manager can preview anyone's. **Make it again** fetches anew. A preview never asks the AI: it shows the summaries already written. Until the Kindle requests a Hub edition, or while Hub generation is off, previews use only the household's sources.

**For the whole household** (managers): **Customization → Daily paper**:
- **Make the paper on the hub** (off: each Kindle makes its own, the hub deletes its readable personal feed lists, and encrypted feed sync keeps working);
- **Make it ahead each morning** and from which hour (each reader's own time);
- **Whole stories**, and how many stories from each feed and in each section;
- **Sources**: GZreader's own feeds by section, each on or off in everyone's paper made on the hub. Your Kindle's own ticks (Settings → Home and tabs → Daily paper → Feeds → Built-in feeds) count only for a paper it makes itself;
- **The household's own feeds**: in everyone's paper while ticked (local news, say), under the section you give them. A new section name makes a new section;
- **Sections the AI writes** (with the [hub's AI](Device-Hub#ai-one-key-for-the-household) on): give a section a name and say what to write ("Horoscope: today's horoscope for each of the twelve signs, two or three warm, light sentences each"; a joke for the day; a word to learn). The hub's AI writes it once a day for everyone, and it's printed at the back of the paper, after the news, marked **Written by the hub's AI**. Up to six; untick one to leave it out, and each person can turn it off on their page. **Today's AI sections** below shows each as written today, with **Write it now** to have it written again;
- **The AI editor picks the stories** (with the [hub's AI](Device-Hub#ai-one-key-for-the-household) on): it reads up to twice as many of each feed's newest stories and chooses what goes in. When several outlets report the same event it keeps one report, the one that reads most factual, complete and even-handed (judged from its headline and how it begins, not by the outlet), and the story says **Also reported by** the others. It takes as many stories from each feed and in each section as the day's news deserves, up to the numbers above (raise them to let it print more on a busy day), and doesn't fetch whole the pages that aren't articles (videos, live pages, listings). Your notes for the editor guide what it picks ("nothing about celebrities"). One request a paper; another Kindle with the same stories gets the same pick. Without the hub's AI, or with an answer it can't use, the paper takes the newest from each feed as usual;
- **Order and choice of stories**: one **Story order** for everyone's paper in place of each Kindle's own: the AI editor's, mixed with or without good news first, newest first, or section by section. **Put first stories that mention** (words or names, commas between, found in a headline or how a story begins) and **The household's own feeds first** open the paper with those stories. **Leave out stories that mention** drops stories, and **Stories no older than** (12 hours to 3 days) sets how fresh they must be;
- **The AI editor**: **Notes for the editor** are added to what the AI is asked when it picks the stories and when it puts a paper in order ("Lead with local news. Keep sports near the end.", say), with **Good news near the front** on or off. For the AI edition, the summaries' length (1–2, 2–4 or 4–6 sentences), how they're written (neutral, plain words, or for young readers) and **Notes for the summaries**. A summary written another way is a new one. **What the AI is asked** shows the instructions as they're sent. Putting the paper in order never drops a story: to drop some, let it pick the stories or use Leave out;
- **Preview the household's paper**: the sources that are on, GZreader's own and the household's.

The AI's part is under **AI → Settings → Daily paper summaries**: on or off, and a model of its own (a cheaper one is usually enough). **The AI editor** on this page has the same **Model for the paper** picker: the service's models, each with what a million tokens cost, or **The hub's model**.

## Without Wi‑Fi

The Kindle 2 and DX get the paper each time they [sync with a computer](Sync-with-a-Computer). Some news sites don't let a web page read their feeds; the sync page names those. There are no pictures or weather this way.

## Choosing feeds

A feed (RSS or Atom) is a site's list of its newest stories.

- **From your phone**: Settings → Home and tabs → Daily paper → Feeds → **Set up from a browser (QR code)**. Tick feeds or paste your own.
- **On the device**: Settings → Home and tabs → Daily paper → **Feeds**. **Built-in feeds** lists BBC News, NPR, Ars Technica, NASA, Literary Hub, Atlas Obscura, Good News Network, Positive News and more. **Add a feed** to type your own.
- **From a file**: put `feeds.txt` in the GZreader folder, one feed per line (`Name | address`, or `Section | Name | address`).
- **On the device hub**: your page (Users, then your name) → **Daily paper** → **Add a feed**: its address, and a name and section if you like. It's locked in your browser for your Kindles alone (the hub can't read it); each adds it at its next check-in, and your other Kindles get it too. Change or remove it on your Kindle.

With a [Device hub](Device-Hub), your feeds and paper settings are the same on all your devices.

## Privacy

The paper is fetched straight from the feeds' sites. Nothing about what you read is sent anywhere.

With a hub, your Kindles send it the feeds your paper is made from, your own included, addresses and all, and the hub fetches them instead of your Kindle. It keeps them in a file of its own (not in its database or its nightly copies) and never writes an address to its log.
