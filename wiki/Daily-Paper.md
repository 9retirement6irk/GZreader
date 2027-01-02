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

### Customize the household paper

Managers can open **Customization → Daily paper** on the hub. Switch between tabs as you work. **Save changes** applies all five tabs to the household’s next papers. **Discard** restores the saved settings. On a phone, Preview and Save stay at the bottom.

- **Setup** lets you choose where the paper is made. **Prepare each morning** starts at the hour you choose in each reader’s local time for people who opened a paper in the past week. Otherwise the hub prepares the paper on request. Turn on **Fetch full articles** for feeds that give only an excerpt. Set the maximum number of stories per feed and per section here.
- **Sources** lists GZreader’s feeds by section. Select a whole section or individual feeds. **Add feed** adds a household RSS or Atom feed. Enter a new section name to create a section. Switch off a feed to keep it for later, or use the trash icon to remove it. Each reader can still add personal feeds. The built-in feeds selected on a Kindle apply when it makes its own paper.
- **Stories** sets the maximum story age and order. **Each Kindle decides** keeps individual preferences. Other orders apply to everyone. To bring local news to the front, turn on **Household feeds first** or enter place names under **Prioritize stories mentioning**. Exclude unwanted topics in the next field. Press Enter or type a comma after each phrase. Both filters check headlines and opening lines.
- **AI editor** lets you choose the paper model, guide story selection and ordering, and set the length, style and instructions for summaries. **Good news near the front** applies when you choose **AI editor** as the household story order. Open **View prompts** to check how your settings change the instructions. The household shares summaries for up to four days. Changing summary instructions starts fresh.
- **AI sections** adds up to six daily features after the news. Start with a suggestion or give your section a name and describe what to write. The hub writes it once a day for everyone. Each reader can turn it off on their own page. After saving, open **Today’s AI sections** to read a feature or use **Write it now** to request it.

Choose **Preview paper** to see how the household’s sources and filters work together before saving. The hub fetches stories and pictures from the selected feeds, including new addresses you’ve entered. It leaves out personal feeds and uses only AI writing it already has. If a preview needs a new AI selection or order, it uses the newest stories or mixes sections. The Kindle’s finished paper may differ.

Enable the [hub’s AI](Device-Hub#ai-one-key-for-the-household) under **AI → Settings → Daily paper summaries**. The **Paper model** picker in the editor changes the same setting. **Let AI choose the stories** under Stories compares up to twice the usual number of recent stories, keeps a balanced report when outlets cover the same event and credits the others. Selection and ordering each use one AI request per paper when needed. Ordering keeps every story. Use the exclusion filter to drop topics.

**Turning off hub delivery** and saving makes each Kindle prepare its own paper. The hub deletes readable copies of personal feed lists. Encrypted feed sync continues.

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
