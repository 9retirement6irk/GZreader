# Home Assistant integration

GZreader has an integration for [Home Assistant](https://www.home-assistant.io/) that connects to your [device hub](Device-Hub). (This is the other way round from the [House](House) tab, where a Kindle controls Home Assistant.) With it, Home Assistant can:

- **show how each Kindle is**: battery, charging, storage, last check-in, online, GZreader and firmware versions, last backup, and the last problem in its log;
- **show each person's games**: games finished, this week and this month, best run, games won with people on the hub, and games going on;
- **send notifications to Kindles**: the hub gives each one to the Kindle when it next checks in, and the Kindle shows it over whatever is on screen;
- **ask a Kindle to** restart GZreader, install an update, back up, or take its sign-ins again (the same as the buttons on its card on the hub).

## Setting it up

1. On the hub, as a manager, open **Devices**. In the **Home Assistant** card at the bottom, choose **Make a token**. Copy the token: the hub shows it only once. (It keeps only a fingerprint of it.)
2. Put the integration in Home Assistant, either way:
   - **HACS**: add GZreader's repository as a custom repository (type *Integration*), then install **GZreader**.
   - **By hand**: copy the `custom_components/gzreader` folder from GZreader's repository into your Home Assistant's `config/custom_components/` folder.
3. Restart Home Assistant, then go to **Settings → Devices & services → Add integration → GZreader**.
4. Give it the hub's address (as you open it in a browser, for example `http://192.168.1.20:8080`) and the token.

Home Assistant then has a device for the hub, for each Kindle and for each person, and looks again every minute. A Kindle that joins the hub later appears by itself.

To stop it, remove the token on the hub's Devices page. Home Assistant then asks for a new one.

## Notifications

Each Kindle has a notify entity (for example `notify.kitchen_kindle_notification`):

```yaml
action: notify.send_message
target:
  entity_id: notify.kitchen_kindle_notification
data:
  title: Dinner
  message: Dinner's ready!
```

**GZreader: Send a notification** (`gzreader.send_notification`) sends to several Kindles at once. Choose Kindles, or people (it goes to each of their Kindles), or **Every Kindle**. **Shown for** is how many seconds it stays on screen. Without it, it stays until it's tapped away.

```yaml
action: gzreader.send_notification
data:
  message: Lights out in ten minutes
  timeout: 60
  device_id: <Maya (GZreader)'s device>
```

What to know:

- **A notification arrives at the Kindle's next check-in.** A Kindle checks in when its Wi-Fi comes on and every half hour while it's awake and in use. An asleep Kindle, or one with Wi-Fi off, shows it once it wakes up and connects. Each Kindle's **Waiting for check-in** sensor counts the notifications and actions it hasn't picked up yet.
- The Kindle's card on the hub lists each notification as **Notification**: waiting, sent to it, or done ("shown") once the Kindle reports back. The activity log says that a notification was sent, but never its words.
- A Kindle needs this GZreader or newer to show notifications. An older one reports "this GZreader doesn't know how".
- **On a touch screen** a notification that fits on one line shows on the bar across the top, as "Title · message", and the page under it stays in use. **OK** or a tap puts it away; one sent with a time goes after it. A longer one shows in the middle of the screen, as on a Kindle with keys.

## Privacy

A token sees every Kindle and person on the hub, as a manager does. It can't read sign-ins, notes, backups or anything in the vault. Make one token for each program, so you can remove one without the others.
