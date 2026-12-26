How to connect GZreader to your servers. A Kindle without Wi‑Fi does this from a computer instead: [Sync with a computer](Sync-with-a-Computer). If you run a [Device hub](Device-Hub), it can sign in all your devices for you.

## The setup page

Set everything up from your phone or computer:

1. On the device, open the quick panel → **Send books** (or **Connect with QR code** on any service's page).
2. **Scan the QR code** with your phone, or type the address shown into any browser and enter the PIN.
3. The phone and the device must be on the same Wi‑Fi.

![The setup page in a computer's browser](https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/browser-setup.png)

The page has a tab for each thing:

- **Books**: Grimmory (password or single sign-on) or [BookOrbit](BookOrbit) (an API key).
- **Notes**: your Memos address and an access token.
- **Calendar**: calendar links and a CalDAV account. → [Calendar](Calendar)
- **House**: your Home Assistant address and a token. → [House](House)
- **Recipes**: your Mealie address and a token, or single sign-on. → [Recipes](Recipes)
- **Podcasts**: your PinePods address and an API key (on Kindles that can play sound). → [Podcasts](Podcasts)
- **Music**: Sign in with Plex. → [Music](Music)
- **Immich**: your photos for the sleep screen (below).
- **AI**: your own key or a service shared through the hub (below).
- **Hub**: join your [Device hub](Device-Hub).
- **Wi‑Fi** (Kindles): the networks the Kindle joins by itself; add one with its password from your phone, or forget one. With a hub, every Kindle on it gets the networks. → [Wi‑Fi](Wi-Fi#add-a-network-from-your-phone)
- **Send books**: pick books on your phone and they go straight to Downloads.
- **Paper and stickers**: for drawings and handwritten notes.
  - **Your own backgrounds**: choose photos or pictures; each is made to fit a page in your browser (grey, or in colour on a colour Kindle; **Pale, to write over** fades it so ink shows) and appears in the Paper window's **Yours** tab. Take one off with its button.
  - **Your own stickers**: SVG or PNG pictures; they appear in the Stickers window's **My stickers** tab. On a Kindle joined to a hub they stay when the hub's packs change.
  - **Paper packs** and **Sticker packs**: **Look for packs to download** lists them (your hub's when the Kindle is joined to one), each with **Download**; one on the Kindle has **Take off**, and **Update** when there's a newer one. The same as the **+ Packs** tabs on the Kindle.
- **Sleep screen**: pick photos for the sleep screen. Under them, **Home wallpaper**: send photos as the picture behind Home and the tabs (made to fit the screen in your browser; **Pale** fades one so Home stays easy to read), choose which of yours is used or **No wallpaper**, and download or take off the wallpaper packs.
- **Access**: a key for servers behind Cloudflare (below).

Press **Back** on the device when you're done. Passwords are never kept: only the sign-in each server gives back.

You can type an address without `https://`. For a server on your home network GZreader also tries plain `http://`; for one on the internet, type `http://` yourself if it really has no HTTPS.

## Immich

Your [Immich](https://immich.app) album's photos for the sleep screen and Home: **Settings → Accounts and services → Photos**. You need the address and an API key (Immich → Account Settings → API Keys, with `album.read`, `asset.read` and `asset.view`). Add `user.read` only to show the account name.

If your Immich uses single sign-on, press **Sign in with single sign-on** on the setup page's Immich tab instead. You need to add the redirect address once, as for [Grimmory](#single-sign-on-sso--oidc).

## Connect to Grimmory or BookOrbit

Open the **Catalog** tab and choose **Connect with QR code**, or **Connect by typing** to use the device's keyboard. For BookOrbit, see [what you need in BookOrbit](BookOrbit#what-you-need-in-bookorbit).

### Single sign-on (SSO / OIDC)

If Grimmory uses single sign-on, the setup page shows **Sign in with** your provider. Set it up once, for every device: add this as an extra redirect URI on Grimmory's client at your identity provider (Authentik, Pocket ID, Authelia, Keycloak…):

    https://9retirement6irk.github.io/GZreader/oauth2-callback

If Grimmory has `ALLOWED_ORIGINS` set, add `https://9retirement6irk.github.io` there too.

That page only passes the sign-in to your device on your home network; it's useless to anyone else. Your phone must be on the device's Wi‑Fi while you sign in. If you'd rather host the page yourself, or use the device's own address, choose that under Settings → Accounts and services → Books → Single sign-on.

## AI

If your [device hub](Device-Hub) offers AI, you can use its service without putting a key on each Kindle. To connect directly, open **Settings → Accounts and services → AI** or the **AI** tab on the setup page. Choose one of these services.

- **Claude**: a key from console.anthropic.com.
- **An OpenAI-style service**: its address, a key and a model (yours or a provider's).

**Try it** checks the key. A key sends nothing by itself; each feature that uses it says so.

If a direct AI connection fails with a TLS record error before GZreader sends the question, GZreader reconnects once. Once the question starts sending, GZreader leaves it to you to decide whether to ask again.

What it's used for:

- **Explain**: select text in a book and tap **?**. Ask more, make it simpler, summarize or translate, and save the answer as a note.
- **Dictionary with AI**: the meaning of a word in its sentence.
- **Translate with AI**.
- [Flashcards](Flashcards), [handwriting to text](Notes#handwriting-to-text), the daily paper's [AI edition](Daily-Paper#the-ai-edition) and the [pen pal](Notes#drawing).

Answers come from an AI and can be wrong. Kindles without Wi‑Fi don't have AI.

## Copy connections from another GZreader

Set up one device, then copy it to the others:

1. On the one that's set up: Settings → General → Transfer or reset → **Send connections to another GZreader**. It shows a PIN.
2. On the new one: **Copy from another GZreader** (in the setup guide, or the same place in Settings). Pick the first device and enter the PIN.
3. Tick what to copy and press **Copy**.

It copies your connections, settings, the game board, and a list of your downloads (downloaded again on the new device). Grimmory asks you to sign in again on the new device. Passwords and keys are never copied with the settings. Everything is encrypted.

Both devices must be on the same Wi‑Fi. If they can't find each other, use **Type its address…**.

## Access (Cloudflare)

If Cloudflare's bot checks block your device, GZreader can send a secret key with each request. On the setup page's **Access** tab, tick *Send the key* and save. The page then shows a rule to paste in Cloudflare (Security → WAF → Custom rules), with the action **Skip**. Bot Fight Mode can't be skipped: turn it off if it blocks the device.

Behind **Cloudflare Access**? Make a service token there and enter its Client ID and Secret on the Access tab.

The key only goes to your own servers.
