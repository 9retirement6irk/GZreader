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

The cards come back to check, with **Save** and **Cancel**. Sent: the text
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

</details>
```

Each card is a folded section, so a Memos without the owner's fork shows the
question with › beside it, and a tap opens its answer. You can edit the deck in Memos; cards written as
`Q:` and `A:` lines (decks made before) are read too.

Not yet: cards from a whole book, or answers to a test's questions from a
book.

## The quiz

The quick panel's **Flashcards** in a book → **Quiz me on this book** or **Quiz
me on all my cards** (each says how many are due). One card at a time, in
large type:

1. Read the question, then tap **Show answer**.
2. Tap **Again** if you missed it, **Got it** if you knew it.

A card you get moves up a box and is shown again after 1, then 3, 7 and 14
days. A missed one goes back to the first box and comes round again before the
quiz ends. At the end it says how many you got right the first time. **Stop**
ends the quiz early; what you answered is kept.

The quiz works with Wi‑Fi off: the decks the Kindle made are kept on it, with
where each card is (`gzreader_flashcards.lua` in GZreader's settings). The
**Flashcards** tile shows when an AI key is set up or there are cards to quiz.

## Decks in the Notes tab

Any note in Memos tagged `#flashcards` with cards in it (folded sections or
`Q:` / `A:` lines, as above) opens in the Notes tab as a deck, as the
Memos fork's web app shows one. Decks you made in Memos or imported into it
work the same as the ones GZreader made.

- **The deck**: one card at a time. Tap the card to turn it over; ‹ › (or a
  swipe, or the page keys) go to the card before or after. The dots under it
  say where you are (past 12 cards: *Card 3 of 40*). The rest of the note
  (its first lines) is above the card. Keyboard Kindles: ◀ ▶ cards, Press
  turns over, **Q** quiz, **M** more.
- **Quiz me**: every card in a random order. A card you miss comes round once
  more, and the end says how many you got right the first time; **Quiz
  again** starts over.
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
  - Nothing is saved to Memos, and this quiz doesn't move cards between the
    boxes of the book quiz above.
- **⋮ → Show as a note** opens the note itself, its cards as folded
  sections. Edit, Pin, Archive and Delete are in the top bar as on any note.
