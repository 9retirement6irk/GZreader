"""Personal decks shared between Last Card and Property Sets."""
from html import escape
import secrets

from . import pages, table_themes, tables

FIELDS = ("Title", "First", "Second", "Third", "Fourth")
EXAMPLES = (
    ("Alpine", "Peak", "Pine", "Snow", "Lake"),
    ("Voyage", "Sail", "Shell", "Reef", "Wave"),
    ("Starfall", "Moon", "Star", "Sun", "Comet"),
    ("Orchard", "Rose", "Leaf", "Bee", "Apple"),
    ("Forest", "Owl", "Fox", "Hare", "Bear"),
)


def portal(handler, get, user, session):
    hub, owner = handler.hub, user["id"]
    csrf, pre = session["csrf"], escape(hub.config.prefix)
    note, values = "", [""] * 5
    if not get:
        data = handler.form()
        if not data or not secrets.compare_digest(data.get("csrf", "").encode(), csrf.encode()):
            return handler.reply(403, pages.message(hub.config, "Not done", "Reload this page and try again.", user, csrf))
        action = data.get("action")
        if action == "delete":
            hub.db.run("DELETE FROM card_themes WHERE user_id=? AND id=?", (owner, data.get("id")))
            return handler.redirect("/card-themes")
        try:
            if action == "generate":
                wish = data.get("wish", "").strip()[:200]
                if not wish:
                    values = list(secrets.choice(EXAMPLES))
                    suits = values[1:]
                    secrets.SystemRandom().shuffle(suits)
                    values[1:] = suits
                else:
                    status, answer = hub.ai.ask({"user_id": owner, "id": None},
                                                {"text": table_themes.PROMPT + wish, "what": "table theme", "max_tokens": 180})
                    if status == 200:
                        values = table_themes.checked(answer["text"])
                    else:
                        note = "The AI usage limit has been reached." if status == 402 else "Could not generate names. Check the Hub AI settings or enter your own."
            elif action == "save":
                values = [data.get(key, "").strip() for key in FIELDS]
                names = table_themes.checked("\n".join(values))
                if values != names:
                    raise tables.Refused("bad_move")
                if table_themes.save(hub.db, owner, names):
                    return handler.redirect("/card-themes")
                note = "Your collection is full. Delete a theme to make room."
        except tables.Refused:
            note = "Use five different names with letters and spaces only. Allow up to 16 letters for the title and 8 for each suit."

    token = '<input type="hidden" name="csrf" value="%s">' % escape(csrf)
    inputs = "".join('<label>%s<input name="%s" value="%s" maxlength="%d" required></label>'
                     % (key, key, escape(value), 8 if i else 16) for i, (key, value) in enumerate(zip(FIELDS, values)))
    shelf = []
    for entry in reversed(table_themes.collection(hub.db, owner)):
        names = entry["names"]
        shelf.append(f'''<article class="deckbox"><div data-preview="{escape("|".join(names[1:]))}"></div>
            <h3>{escape(entry["label"])}</h3><p>{escape(" · ".join(names[1:]))}</p>
            <details><summary>Delete…</summary><form method="post">{token}
            <input type="hidden" name="id" value="{entry["id"]}">
            <button class="plain" name="action" value="delete">Delete this theme</button></form></details></article>''')
    ai = ('<label>Describe your theme<input name="wish" maxlength="200" placeholder="A city under the sea"></label>'
          '<p class="note">Your description goes to the Hub’s AI service. Leave it blank for a local surprise.</p>'
          if hub.ai.ready() else '<p class="note">Generate a surprise from built-in names or enter your own. Enable Hub AI for custom prompts.</p>')
    body = f'''<style>{pages.NOTES_STYLE}
    .deckfields,.decks {{display:grid;align-items:start;gap:1rem;grid-template-columns:repeat(auto-fit,minmax(min(100%,16rem),1fr))}}
    .deckbox {{border:1px solid #89898966;border-radius:1rem;padding:1rem;min-width:0}}
    .deckbox label {{display:block;margin:.4rem 0}} .deckbox input {{width:100%;box-sizing:border-box}}
    .deckbox [data-preview] {{display:flex;gap:2%;max-width:27rem;margin:auto}}
    .deckbox [data-preview]>div {{width:23.5%}} .deckbox svg {{width:100%;height:auto;display:block}} .deckbox summary {{cursor:pointer}}
    </style><div class="userhead"><h1>Customization</h1></div>{pages.custom_tabs(hub.config, "cardthemes", user)}
    <h2>Card themes</h2><p>Choose a saved theme when starting Last Card or Property Sets. Your readers get it at their next check-in.
    Only the names of the set you play are shared at the table.</p>
    <p role="status">{note}</p><div class="deckfields">
    <form class="deckbox" method="post">{token}<h3>Inspiration</h3>{ai}
    <button name="action" value="generate">Generate theme</button></form>
    <form class="deckbox" id="deckeditor" method="post">{token}<h3>Review your set</h3><div data-preview=""></div>
    <p class="note">The four suits become districts in Property Sets. Use distinct names with letters and spaces only.</p>{inputs}
    <button name="action" value="save">Save theme</button></form></div>
    <h2>Your collection · {len(shelf)} of {table_themes.LIMIT}</h2><div class="decks">{"".join(shelf) or "No themes saved yet."}</div>
    <script src="{pre}/static/cardart.js"></script>'''
    return handler.reply(200, pages.page(hub.config, "Card themes", body, user, csrf, "cardthemes"), scripted=True)
