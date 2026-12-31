"""Daily paper settings for managers. One HTML form, enhanced with tabs and a draft reader."""
from html import escape

from . import dailypaper as dp, pages, paper

ASSETS = {
    "/dailypaper/editor.js": ("dailypaper.js", "text/javascript; charset=utf-8"),
    "/dailypaper/editor.css": ("dailypaper.css", "text/css; charset=utf-8"),
    "/dailypaper/river.png": ("river.png", "image/png"),
    "/dailypaper/book.svg": ("book.svg", "image/svg+xml"),
}
POLICY = ("default-src 'none'; script-src 'self'; worker-src 'self'; connect-src 'self'; style-src 'self' 'unsafe-inline'; "
          "font-src 'self'; img-src 'self'; manifest-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'")

PAPER_FRESH = ((12, "12 hours"), (24, "a day"), (36, "36 hours"), (48, "2 days"), (72, "3 days"))
PAPER_LENGTHS = (("short", "Short: 1 or 2 sentences"), ("usual", "Usual: 2 to 4 sentences"), ("long", "Longer: 4 to 6 sentences"))
PAPER_STYLES = (("neutral", "Neutral"), ("plain", "Plain words"), ("young", "For young readers"))


def _options(choices, chosen):
    return "".join('<option value="%s"%s>%s</option>' % (escape(str(k)), " selected" if k == chosen else "", escape(label)) for k, label in choices)


# (examples for an empty row of Sections the AI writes: a name and what to write)
PAPER_AI_EXAMPLES = [("Horoscope", "Today's horoscope for each of the twelve signs: two or three warm, light sentences each."),
                     ("Joke of the day", "One gentle joke the whole household can enjoy."),
                     ("A word to learn", "One useful word: what it means, and a sentence that uses it."),
                     ("Riddle", "A riddle for the day, with its answer at the end.")]


def paper_written_part(config, csrf, written, day_text, ai_on):
    """Customization → Daily paper: each AI section as written for today (`written`: [ (n, section, pieces or None) ]),
    with Write it now (while the hub's AI is on for the paper)."""
    if not written:
        return ""
    rows = []
    for n, sec, pieces in written:
        read = ('<details><summary>Read it</summary>%s</details>' % "".join('<h4>%s</h4><p class="note">%s</p>' % (escape(p["title"]), escape(p["text"]))
                                                                         for p in pieces)) if pieces else ""
        state = ("written for " + escape(day_text)) if pieces else "not written yet: the first paper of the day writes it" if ai_on else \
            "not written: the hub's AI for the paper is off"
        button = ('<form method="post" action="%s/dailypaper/ai-write#sections" class="inline">%s<input type="hidden" name="n" value="%d">'
                  '<button class="plain">%s</button></form>' % (escape(config.prefix), pages.hidden(csrf), n, "Write it again now" if pieces else "Write it now")) if ai_on else ""
        rows.append('<div class="written"><b>%s</b> <span class="note">%s</span>%s%s</div>'
                    % (escape(sec["name"]), "off" if not sec["on"] else state, button, read))
    return '<div class="card dp"><h3>Today\'s AI sections</h3>%s</div>' % "".join(rows)


def prompts(s):
    """The same prompt builders used for actual papers, with placeholders for today's story count."""
    return [dp.pick_system(s["per_feed"], s["per_section"], "N", "a third of N (5 at least)", s["editor_notes"]),
            dp.order_system(s["ai_good"], True, s["editor_notes"]),
            dp.summary_system(s["summary_length"], s["summary_style"], s["summary_notes"])]


def preview(edition, why, making):
    """Only send what the reader needs. In particular, leave out the feed list and raw articles."""
    if making:
        return {"making": True}
    if not edition:
        return {"error": {"no feeds": "Select a source or add a household feed first.",
                          "unreachable": "The hub couldn’t reach any feeds. Check the addresses and try again.",
                          "empty": "No stories matched. Check the feeds and filters."}.get(why, "Couldn’t make a preview. Try again.")}
    stories = []
    for section, index in dp.reading_order(edition):
        group = edition["sections"][section - 1]
        item = group["items"][index - 1]
        text, summary = pages._story_text(item)
        link = item.get("link") or ""
        stories.append({"section": group["topic"], "title": item["title"], "feed": item.get("source") or "",
                        "text": item["text"] if item.get("ai_written") else text, "summary": summary,
                        "picture": (item.get("pic") or {}).get("id"), "also": item.get("also") or [],
                        "link": link if link.startswith(("http://", "https://")) else ""})
    return {"day": dp.date_text(edition["day"]), "stories": stories,
            "failed": len(edition.get("failed") or []), "excluded": edition.get("left_out", 0)}


def card(symbol, title, body, action=""):
    return (f'<section class="card"><div class="hd"><span data-icon="{symbol}"></span>'
            f'<h2>{title}</h2>{action}</div>{body}</section>')


def switch(s, key, label, help_text, extra=""):
    checked = " checked" if s[key] else ""
    return (f'<div class="row" id="row-{key}"><div><label class="switchrow"><span><span class="label">{label}</span>'
            f'<span class="small">{help_text}</span></span>'
            f'<input type="checkbox" class="switch" role="switch" aria-label="{label}" name="{key}" value="1"{checked}>'
            f'</label>{extra}</div></div>')


def select(s, key, label, choices, help_text=""):
    return (f'<label class="field"><span>{label}</span><span class="select">'
            f'<select name="{key}">{_options(choices, s[key])}</select><span data-icon="down"></span></span>'
            f'<small>{help_text}</small></label>')


def delivery(s, readers):
    hours = [(h, "%d:00 %s" % (h % 12 or 12, "AM" if h < 12 else "PM")) for h in range(24)]
    time = (f'<div class="time"><span class="select"><span data-icon="clock"></span>'
            f'<select name="hour" aria-label="Start time">{_options(hours, s["hour"])}</select><span data-icon="down"></span>'
            '</span><span class="small">Each reader’s local time</span></div>')
    who = ("For the %d readers who opened a paper in the past week." % readers if readers > 1 else
           "For one reader who opened a paper in the past week." if readers else
           "For readers active in the past week. No recent readers yet.")
    morning = switch(s, "ahead", "Prepare each morning", f'<span id="readers">{who}</span>'
                     '<span id="on-demand" hidden>Prepare each paper when a reader asks for it.</span>', time)
    warning = ('<p class="notice" id="local">Each Kindle makes its own paper. Saving with hub delivery off deletes '
               'readable copies of personal feed lists from the hub. Encrypted sync continues.</p>')

    def step(key, label, low, high):
        return (f'<div><div class="limittitle">{label}</div><div class="number">'
                f'<button type="button" data-step="-1" aria-label="Decrease {label}"><span data-icon="minus"></span></button>'
                f'<input type="number" inputmode="numeric" name="{key}" aria-label="{label}" min="{low}" max="{high}" required value="{s[key]}">'
                f'<button type="button" data-step="1" aria-label="Increase {label}"><span data-icon="plus"></span></button></div></div>')

    return (card("sun", "Delivery", switch(s, "on", "Make the paper on the hub",
                                          "Combine household feeds with each reader’s own sources.") + morning + warning) +
            card("news", "Paper length", switch(s, "full", "Fetch full articles", "Get the full story when a feed only includes an excerpt.") +
                 '<div class="limits">' + step("per_feed", "Stories per feed", 1, 10) + step("per_section", "Stories per section", 3, 16) + '</div>'))


def entries(s, feeds):
    """Keep editable rows for script-free use. The dialog edits a copy, then updates the same form fields."""
    rows = []
    used = {a["name"].casefold() for a in s["ai_sections"]}
    ideas = iter(e for e in PAPER_AI_EXAMPLES if e[0].casefold() not in used)
    key, items, limit = ("f", s["feeds"], dp.MAX_HOUSEHOLD) if feeds else ("a", s["ai_sections"], dp.MAX_AI_SECTIONS)
    for i in range(limit):
        item = items[i] if i < len(items) else {}
        checked = " checked" if item.get("on", True) else ""
        name = escape(item.get("name") or "")
        if feeds:
            fields = (f'<label>Feed name<input type="text" name="f_name_{i}" value="{name}" maxlength="80" placeholder="Local paper"></label>'
                      f'<label>Section<input type="text" name="f_topic_{i}" value="{escape(item.get("topic") or "")}" maxlength="40" placeholder="Around here"></label>'
                      f'<label>RSS or Atom URL<input type="text" inputmode="url" name="f_url_{i}" value="{escape(item.get("url") or "")}" '
                      'maxlength="2008" placeholder="https://example.com/news.xml"></label>')
        else:
            title, prompt = ("", "") if item else next(ideas, ("Morning poem", "What to write each day"))
            fields = (f'<label>Section name<input type="text" name="a_name_{i}" value="{name}" maxlength="40" placeholder="{escape(title)}"></label>'
                      f'<label>What should the AI write?<textarea name="a_prompt_{i}" rows="4" maxlength="{dp.MAX_AI_PROMPT}" '
                      f'placeholder="{escape(prompt)}">{escape(item.get("prompt") or "")}</textarea></label>')
        rows.append(f'<div class="record"><div class="stack">{fields}</div><div class="tools">'
                    f'<input type="checkbox" class="switch" role="switch" name="{key}_on_{i}" value="1"{checked} aria-label="Include in the paper">'
                    '</div></div>')
    return f'<div id="records-{key}">{"".join(rows)}</div>'


def sources(s):
    groups = {}
    for fid, topic, name, site, _off in paper.DEFAULT_FEEDS:
        check = " checked" if s["sources"].get(fid) else ""
        groups.setdefault(topic, []).append(
            f'<label class="choice" title="{escape(site)}"><input type="checkbox" aria-label="{escape(topic)} · {escape(name)}" '
            f'name="src_{escape(fid)}" value="1"{check}>{escape(name)}</label>')
    topics = "".join(f'<div class="topic"><div class="sm"><h3>{escape(name)}</h3><button type="button" class="text group"></button></div>'
                     f'<div class="choices">{"".join(choices)}</div></div>' for name, choices in groups.items())
    return (card("feed", "Household feeds", '<p class="small">Add a local paper or another RSS feed for everyone.</p>' + entries(s, True),
                 '<button type="button" class="btn" data-add="f"><span data-icon="plus"></span>Add feed</button>') +
            card("list", "Included sources", '<p class="small">Choose shared feeds by section. Readers can still add personal feeds.</p>' +
                 topics, '<span class="bubble" id="included"></span>'))


def stories(s):
    def phrases(key, title, hint):
        return (f'<label class="field"><span>{title}</span><input type="text" class="phrases" name="{key}" '
                f'value="{escape(", ".join(s[key]))}" maxlength="900" placeholder="{hint}"></label>')

    orders = (("kindle", "Each Kindle decides"), ("ai", "AI editor")) + pages.PAPER_ORDERS[2:]
    return (card("list", "Story selection", '<div class="stack">' +
                 switch(s, "ai_pick", "Let AI choose the stories", "Group duplicate reports and choose the clearest coverage.") +
                 select(s, "order", "Story order", orders, '<span id="order-help">Each Kindle decides unless you choose a household order.</span>') +
                 select(s, "fresh_hours", "Maximum story age", PAPER_FRESH, "If nothing is recent enough, keep the newest story from that feed.") +
                 '<details><summary>How AI picks stories<span data-icon="down"></span></summary>'
                 '<p>The editor compares headlines and opening lines from up to twice the usual number of stories. '
                 'It chooses one balanced report for each event and credits the other outlets.</p>'
                 '<p>Selection and ordering each use one AI request per paper. Without AI, the hub uses the newest stories from each feed '
                 'and falls back to mixed order for AI ordering.</p></details></div>') +
            card("custom", "Priorities &amp; filters", '<div class="stack">' +
                 switch(s, "lead_household", "Household feeds first", "Lead with stories from your shared RSS feeds.") +
                 phrases("lead_words", "Prioritize stories mentioning", "City, team, person…") +
                 phrases("leave_out", "Exclude stories mentioning", "Words or names…") +
                 '<p class="small">Separate phrases with commas. Matches use headlines and opening lines.</p></div>'))


def editor(s, ai, models, pre):
    active = bool(ai and ai["on"])
    status = "Hub AI on" if active else "Hub AI off" if ai else "Set up AI"
    status_class = "modelstate" if active else "modelstate off"
    picker = ""
    if models:
        picker = ('<input type="hidden" name="paper_model_form" value="1"><div class="dp-model">' +
                  pages.model_picker("dp-paper-model", "paper_model", "Paper model", models["listed"], models["priced"],
                                     models["chosen"], same="The hub's model" + (" (%s)" % models["hub"] if models["hub"] else "")) + '</div>')
    if not active:
        picker = '<p class="notice">Turn on the daily paper in AI settings to use the hub’s editor and summaries.</p>' + picker
    examples = "".join(f'<h3>{title}</h3><p class="prompt">{escape(text)}</p>' for title, text in
                       zip(("Picking stories", "Ordering stories", "Writing a summary"), prompts(s)))
    return (card("ai", "AI editor", '<div class="stack">' + picker +
                 switch(s, "ai_good", "Good news near the front", "Give hopeful stories priority when AI orders the paper.") +
                 f'<label class="field"><span>Notes for the editor</span><textarea name="editor_notes" rows="3" maxlength="{dp.MAX_NOTES}" '
                 f'placeholder="What should the editor prioritize?">{escape(s["editor_notes"])}</textarea></label>'
                 '<p class="small">These notes guide selection and ordering. Use the filters in Stories to exclude topics.</p></div>',
                 f'<a class="{status_class}" title="AI settings" href="{pre}/ai/settings#ai-paper">{status}</a>') +
            card("page", "AI summaries", '<div class="stack"><div class="two">' +
                 select(s, "summary_length", "Length", PAPER_LENGTHS) + select(s, "summary_style", "Writing style", PAPER_STYLES) +
                 f'</div><label class="field"><span>Notes for the summaries</span><textarea name="summary_notes" rows="2" maxlength="{dp.MAX_SUMMARY_NOTES}" '
                 f'placeholder="Anything to keep in mind?">{escape(s["summary_notes"])}</textarea></label>'
                 '<p class="small">Everyone gets the same summary. It’s kept for four days or until these settings change.</p>'
                 '<details id="prompts"><summary>View prompts<span data-icon="down"></span></summary>'
                 f'<p class="small">N stands for today’s story count.</p><div>{examples}</div></details></div>'))


def sections(s, ai_on, pre):
    ideas = "".join(f'<div class="entry"><div><h3>{escape(name)}</h3><p>{escape(prompt)}</p></div>'
                    f'<button type="button" class="square" aria-label="Try {escape(name)}"><span data-icon="plus"></span></button></div>'
                    for name, prompt in PAPER_AI_EXAMPLES)
    need = "" if ai_on else (f'<p class="notice">To write these sections, enable the daily paper in '
                            f'<a href="{pre}/ai/settings#ai-paper">AI settings</a>.</p>')
    return (card("pen", "AI sections", '<p class="small">The hub writes each section once a day at the back of the paper. '
                 'Readers can turn them off individually.</p>' + need + entries(s, False) +
                 '<div class="between sm"><span class="small" id="section-count"></span>'
                 '<button type="button" class="btn" data-add="a"><span data-icon="plus"></span>Add section</button></div>') +
            card("ai", "Ideas to try", f'<div id="ideas">{ideas}</div>'))


def page(config, user, csrf, s, ai, readers, notice, error, written, day, models):
    pre = escape(config.prefix)
    ai_on = bool(ai and ai["on"])
    panels = [("setup", "Setup", delivery(s, readers)), ("sources", "Sources", sources(s)),
              ("stories", "Stories", stories(s)), ("editor", "AI editor", editor(s, ai, models, pre)),
              ("sections", "AI sections", sections(s, ai_on, pre))]
    tabs = "".join(f'<button type="button" class="tab" role="tab" id="tab-{key}" aria-controls="panel-{key}">{label}'
                   + ('<span class="bubble" id="source-count"></span>' if key == "sources" else "") + '</button>'
                   for key, label, _ in panels)
    parts = "".join(f'<div id="panel-{key}" class="panel" aria-labelledby="tab-{key}">{part}</div>' for key, _, part in panels)
    flash = (f'<p class="notice" role="status">{escape(notice)}</p>' if notice else "") + (
        f'<p class="notice danger" role="alert">{escape(error)}</p>' if error else "")
    body = f"""
    <div class="frame layout" data-prefix="{pre}">
      <aside><div class="rail"><div class="caps">Customization</div>{pages.custom_tabs(config, "dailypaper")}</div></aside>
      <div class="content">
        <button type="button" class="crumb" aria-expanded="false"><span data-icon="custom"></span>Customization<span data-icon="down"></span></button>
        <div class="intro">
          <div><h1>Daily paper</h1><p>Choose what goes into your household’s paper and when it’s ready.</p></div>
          <div class="actions">
            <a class="btn" id="preview" href="{pre}/dailypaper/preview"><span data-icon="eye"></span>Preview paper</a>
            <button class="btn primary" type="submit" form="settings"><span data-icon="check"></span>Save changes</button>
          </div>
        </div>
        {flash}
        <nav id="tabs" role="tablist" aria-label="Daily paper settings" hidden>{tabs}</nav>
        <div class="columns">
          <div id="panels">
            <form id="settings" method="post" action="{pre}/dailypaper/settings">
              {pages.hidden(csrf)}<input type="hidden" name="switches" value="1">{parts}
            </form>
            <div id="written">{paper_written_part(config, csrf, written, day, ai_on)}</div>
          </div>
          <div class="right"><div id="edition"></div><div id="status" class="saved" role="status"></div></div>
        </div>
      </div>
    </div>
    <dialog aria-labelledby="modalTitle"></dialog>
    <div id="toast" role="status"></div>
    <script src="{pre}/dailypaper/editor.js"></script>"""
    return pages.page(config, "Daily paper", body, user, csrf, tab="dailypaper", stylesheet="/dailypaper/editor.css")
