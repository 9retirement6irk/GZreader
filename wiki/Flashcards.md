Question-and-answer cards made from what you read by your AI service, kept as
notes in [Memos](Notes), and a quiz on the Kindle.

## Making cards

You need an AI key ([Setup page and connections → AI](Setup-Page-and-Connections#ai)).

- **From a chapter**: in a book, the quick panel's **Flashcards** → **Make
  cards from this chapter**. It asks first, saying how many words of the
  chapter go to your AI service (a long chapter: its first 12,000 characters or
  so). Ten cards are made.
- **From selected text**: select some text, then **Flashcards (AI)** in the
  selection menu (under **More** in the row of icons). Five cards are made.

The cards come back to check on the same deck screen as a deck in the Notes
tab (below): flip through them, then **Save** or **Cancel**. Each card has a
short answer and a note saying why it's right. Sent: the text
(the chapter or the selection), and the book's title and author. An AI wrote
the cards and they can be wrong.

**Save** keeps them on the Kindle, and when Memos is connected also as a
private note in Memos, tagged `#flashcards`:

```
#flashcards
**Flashcards: Moby-Dick** · Loomings

<details>
<summary>Who tells the story?</summary>

Ishmael.

> [!NOTE]
> He opens the book with "Call me Ishmael."

</details>
```

Each card is a folded section, so a Memos without the owner's fork shows the
question with › beside it, and a tap opens its answer. The callout is the
card's note: the fork and GZreader draw it under the answer. You can edit the deck in Memos; cards written as
`Q:` and `A:` lines (decks made before) are read too.

Not yet: cards from a whole book, or answers to a test's questions from a
book.

## The quiz

The quick panel's **Flashcards** in a book → **Quiz me on this book** or **Quiz
me on all my cards** (each says how many are due), on the same quiz screen as
the Notes tab's. One card at a time, in large type:

1. Read the question, then tap **Show answer** (its note shows under it).
2. Tap **Again** if you missed it, **Got it** if you knew it.

**See this book's cards** shows them on the deck screen (its **Quiz me** asks
them all, and moves them in the boxes the same way).

A card you get moves up a box and is shown again after 1, then 3, 7 and 14
days. A missed one goes back to the first box and comes round again before the
quiz ends. At the end it shows how many you got right the first time, how long
it took and the cards you missed, with **Retake the N missed**, **Retake
all** and **Save to Memos**. ✕ ends the quiz early; what you answered is
kept.

**Save to Memos** puts the result on each deck's note in Memos as a private
comment, as a quiz in the Notes tab does. One quiz can mix several decks, so
each deck gets its own result (its cards, how many you got right the first
time, the ones you missed, its share of the time), and the button says how
many decks: *Save to Memos (2 decks)*. The note is found by its cards' questions
when the comments are sent, so it still works after you edit the deck in
Memos, as long as the questions asked are still in it. Decks made while Memos
wasn't connected have no note to save on. The deck in the Notes tab and the
fork then show these results with the others.

The quiz works with Wi‑Fi off: the decks the Kindle made are kept on it, with
where each card is (`gzreader_flashcards.lua` in GZreader's settings). The
**Flashcards** tile shows when an AI key is set up or there are cards to quiz.

## Decks in the Notes tab

Any note in Memos tagged `#flashcards` with cards in it (folded sections or
`Q:` / `A:` lines, as above) opens in the Notes tab as a deck, as the
Memos fork's web app shows one. Decks you made in Memos or imported into it
work the same as the ones GZreader made.

- **A card's note**: a callout in its answer (`> [!NOTE]`, or TIP, IMPORTANT,
  WARNING, CAUTION), or else whatever follows the answer's first paragraph,
  as the fork reads it. It shows under the answer on the back of the card,
  drawn as the callout is in a note (its kind's colour on a colour Kindle),
  and in the quiz only once you've answered, so it never gives the right
  choice away.
- **Index cards**: every card (in the deck, the quiz and a book's cards) is
  drawn as the Memos fork's index card: a red line under its top, faint blue
  rules down it (greys on a grey Kindle), the cards under it a shade darker.
- **The deck**: one card at a time. Tap the card to turn it over; ‹ › (or a
  swipe, or the page keys) go to the card before or after. The dots under it
  say where you are (past 12 cards: *Card 3 of 40*). The rest of the note
  (its first lines) is above the card. Keyboard Kindles: ◀ ▶ cards, Press
  turns over, **Q** quiz, **M** more.
- **The quiz is an exam paper on a clipboard**: each card a numbered
  question, its answers as bubbles to fill in (keyboard Kindles: Q, W, E, R).
  A wrong pick gets the red pen's ✗ and the right answer a red circle; the
  card's note is written in red under them. Turned over by hand, the answer
  is written in red under the question, with **Again** and **Got it**. At
  the end the grade is circled at the top, the cards you missed are corrected
  down the page (your answer struck through, the right one in red), and the
  buttons are **Retake the N missed**, **Retake all** and **Save to Memos**.
- **Quiz me**: every card in a random order. A card you miss comes round once
  more. The end shows how many you got right the first time, how long it took,
  last time's score and each card you missed (your answer, the right one, its
  note), with **Retake the N missed**, **Retake all** and **Save to Memos**.
- **Save to Memos** adds the result as a private comment on the note, in
  the fork's format (the score, then the cards missed in a folded section).
  Without Wi‑Fi it waits and goes with the next sync. Only a quiz on the whole
  deck is saved. Comments don't show as notes on the board.
- **Your scores**: the deck shows your last quiz, how many and your best, a
  line of your recent scores (the last eight, oldest at the left), and **Quiz the cards I keep missing** (missed in two
  of your last five), read from your saved results.
  - **Multiple choice** when your Memos is the owner's fork with **Text
    generation** set up (Settings → AI there): its AI writes three wrong
    answers for each card, shown with the right one. Tap one (keyboard Kindles:
    Q, W, E, R, or ▲ ▼ and Press); the right answer is marked (green on a
    colour Kindle), and yours if it wasn't. A window waits while they're
    written, with **Start without them**. They're kept on the Kindle for that
    deck, so the next quiz on it needs no Wi‑Fi; editing the deck asks again.
  - Otherwise (a stock Memos, Wi‑Fi off, no text generation, a card too long
    to choose from): **Show answer**, then **Again** or **Got it**.
  - Sent: only the note's name. The fork reads the cards from the note itself,
    and only from a note you can read (20 quizzes an hour each).
  - Only Save to Memos writes to Memos, and this quiz doesn't move cards
    between the boxes of the book quiz above.
- **⋮ → Show as a note** opens the note itself, its cards as folded
  sections. Edit, Pin, Archive and Delete are in the top bar as on any note.
