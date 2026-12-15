# Printing

GZreader prints pages of the book you're reading, and your notes, on a printer on your Wi-Fi. It talks to the printer directly (IPP, the protocol AirPrint and IPP Everywhere printers speak), so no computer or print server is needed.

## Set up a printer

**Settings → General → Printing → Set up a printer.** GZreader looks for printers that announce themselves on your Wi-Fi and lists them. If yours isn't listed (it may be asleep), choose **Type its address…** and give the printer's IP address or name. Most printers need nothing more; a few need the whole address, such as `ipp://192.168.1.20/ipp/print`, or `http://server:631/printers/Name` for a printer shared by a CUPS server.

The same page has:

- **Paper**: Letter, A4, Legal or A5. It starts as what the printer says it is loaded with.
- **Print in black and white** (colour Kindles): off, colour pages print in colour on a colour printer.
- **Print a test page**: one page that says the Kindle and the printer talk.
- **Forget this printer**.

The first time you print without a printer set up, GZreader looks for one first.

## Print from a book

Open the quick panel in a book and tap **Print**:

- **This page** prints the page showing.
- **Pages…** takes pages such as `3-5` or `2, 7-9`. For an EPUB these are the pages as the book is laid out now, with your font and margins. Up to 50 pages at a time; more than ten are asked about first.

A page prints as you see it, highlights included, without the status bars. A PDF's page is drawn again for the paper, so it is as sharp as the printer allows, whatever the Kindle's screen.

The Print tile can be hidden in Settings → Home and tabs → Quick panel.

## Print a note

Open a note, then its options → **Print…**. The note's text is laid out for the paper: headings, lists, checkboxes and code. Each drawing or picture attached to the note gets a page of its own after the text.

## Print a drawing

In the drawing screen, open **⋮** (Options) → **Print**. A drawing with several pages (a notebook, a planner) has **Print this page** and **Print all pages**. Each page prints as it is on the screen, with its paper (lines, a template, the PDF page you're writing on) and without the tools. It doesn't need saving first, and the screen stays on your page while it prints.

Printing a note also prints its drawings, each on a page of its own at the size it was drawn. There a drawing is only its ink: for the page with its paper, print from the drawing screen.

## Things to know

- A banner across the top of the screen shows where the job is (making pages ready, sending, waiting for the printer) and has **Cancel**. The Kindle is yours meanwhile: keep reading, turn pages, write a note. Cancelling stops before anything is sent; what the printer already has, it prints. When it's done the banner says so for a few seconds and goes; if it didn't print, the banner stays until you tap it. One print at a time.
- The banner is thin, and the page under it is drawn a little lower while it's up, so a toolbar or a close button at the top of a page can still be tapped. The last strip at the foot of the page is off the screen until the print ends (on Home and the tabs that's the tab names; their icons still show). A book being read and a drawing you're writing on stay where they are. A page opened while it prints goes under the banner too.
- The printer has to take **PDF or JPEG**. Nearly all network printers from the last ten years take at least one. A printer that takes PDF gets all the pages as one job. One that only takes JPEG gets a job for each page, so its pages can mix with someone else's on a shared printer.
- **The print window** comes first, wherever you print from: the paper size (Letter, A4, Legal, A5), **One side** or **Both sides** (turned on the long edge; only on a printer that can), **Colour** or **Black and white** (on a colour Kindle), the number of copies (up to 9), the printer, and **Print**. In a book it also has **This page** and **Pages…**. Your choices are kept for next time, except copies.
- Printers that ask for a password aren't supported.
- Not on Kindles that sync through a computer (no Wi-Fi).
- GZreader's log never holds the printer's address or name, only that pages were sent and what the printer answered.

The idea comes from [koreader-print](https://github.com/myviscariaalc-droid/koreader-print), a KOReader plugin that prints over IPP. GZreader's printing is written from scratch and makes its pages on the Kindle, so it needs no converter on another machine.
