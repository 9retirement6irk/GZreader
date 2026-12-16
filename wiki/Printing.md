# Printing

GZreader prints pages of the book you're reading, and your notes, on a printer on your Wi-Fi. It talks to the printer directly (IPP, the protocol AirPrint and IPP Everywhere printers speak), so no computer or print server is needed.

## Set up a printer

**Settings → General → Printing → Set up a printer.** GZreader looks for printers that announce themselves on your Wi-Fi and lists them. If yours isn't listed (it may be asleep), choose **Type its address…** and give the printer's IP address or name. Most printers need nothing more; a few need the whole address, such as `ipp://192.168.1.20/ipp/print`, or `http://server:631/printers/Name` for a printer shared by a CUPS server.

The same page has:

- **Paper**: Letter or A4. It starts as what the printer says it is loaded with.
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

- A window shows where the job is (making pages ready, sending, waiting for the printer) and has **Cancel**. Cancelling stops before anything is sent; what the printer already has, it prints.
- The printer has to take **PDF or JPEG**. Nearly all network printers from the last ten years take at least one. A printer that takes PDF gets all the pages as one job. One that only takes JPEG gets a job for each page, so its pages can mix with someone else's on a shared printer.
- One side of the paper only, for now.
- Printers that ask for a password aren't supported.
- Not on Kindles that sync through a computer (no Wi-Fi).
- GZreader's log never holds the printer's address or name, only that pages were sent and what the printer answered.

The idea comes from [koreader-print](https://github.com/myviscariaalc-droid/koreader-print), a KOReader plugin that prints over IPP. GZreader's printing is written from scratch and makes its pages on the Kindle, so it needs no converter on another machine.
