#!/usr/bin/env python3
"""GZreader's paper packs: more pages to draw and write on, which aren't part
of GZreader. Each pack is downloaded from the Paper window's "+ Packs" tab and
kept on the Kindle (gzreader_paperpacks.lua, gzreader_packs.lua).

    python3 tools/gzreader/make_paper_packs.py [font.ttf]

writes docs/papers/index.json (the packs: names, tab colours, each paper's id,
name, size and its tile's id) and docs/papers/files/<id>.png, where <id> is
the first 16 hex digits of the file's SHA-256 (a Kindle keeps a file only
when that matches). The same files go to hub/gzhub/paper_packs: a device hub
starts its own paper library from them (hub/gzhub/pictures.py).

A page is 1113 x 1440 (Memos' stored size for a letter page), drawn as the
papers that come with GZreader are (make_notepaper.py: blue rules, grey
words, a few colours; a palette PNG). A tile is the chooser's small picture:
a corner of the page, its lines darker.

Run again only to add or change a paper: a page drawn on one is known by its
picture's bytes, so a changed file is a new paper to pages already drawn on
the old one. (Pillow's version can change the bytes too: files that are
there are kept unless --force.)
"""
import hashlib
import json
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_notepaper as N  # noqa: E402
from make_notepaper import W, H, LEFT, RIGHT, LINE, SOFT, RED, TEXT, WHITE, page, hline, vline, dashed, font  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
# (the site's copy, for Kindles without a hub; the hub image's copy, which a hub starts its own paper library from)
OUTS = [os.path.join(ROOT, "docs", "papers"), os.path.join(ROOT, "hub", "gzhub", "paper_packs")]
TOP, BOTTOM = 90, H - 70
BOX = (140, 140, 140)
TEAL, GREEN, PURPLE, YELLOW, ROSE = (168, 214, 214), (196, 222, 170), (200, 190, 228), (250, 232, 150), (244, 196, 206)
N.FILLS = tuple(N.FILLS) + (YELLOW, ROSE)  # (a tile keeps the bands' colours as they are)


def words(d, x, y, text, size=24, fill=TEXT, anchor="la"):
    d.text((x, y), text, font=font(size), fill=fill, anchor=anchor)


def box(d, x0, y0, x1, y1, grey=LINE, width=2, fill=None):
    d.rectangle([x0, y0, x1, y1], outline=grey, width=width, fill=fill)


def band(d, y0, y1, colour, text=None, x0=LEFT, x1=RIGHT):
    d.rectangle([x0, y0, x1, y1], fill=colour)
    if text:
        words(d, x0 + 14, (y0 + y1) // 2, text, 26, (70, 70, 70), "lm")


# ---------------------------------------------------------------- grids and guides

def isometric(dots=False):
    im, d = page()
    step = 44
    rise = step * math.sqrt(3) / 2
    if dots:
        row = 0
        y = TOP
        while y <= BOTTOM:
            x = LEFT + (step / 2 if row % 2 else 0)
            while x <= RIGHT:
                d.ellipse([x - 2.5, y - 2.5, x + 2.5, y + 2.5], fill=(150, 150, 150))
                x += step
            y += rise
            row += 1
        return im
    x = LEFT
    while x <= RIGHT:
        vline(d, round(x), TOP, BOTTOM, SOFT, 1)
        x += rise
    k = math.tan(math.radians(30))
    span = RIGHT - LEFT
    c = TOP - span * k
    while c <= BOTTOM + span * k:
        for sign in (1, -1):
            # y = c + sign * k * (x - LEFT), clipped to the page's box
            pts = []
            for x in (LEFT, RIGHT):
                pts.append((x, c + sign * k * (x - LEFT)))
            (x0, y0), (x1, y1) = pts
            lo, hi = TOP, BOTTOM
            if (y0 < lo and y1 < lo) or (y0 > hi and y1 > hi):
                continue

            def clip(xa, ya, xb, yb):
                if ya < lo:
                    xa, ya = xa + (lo - ya) * (xb - xa) / (yb - ya), lo
                if ya > hi:
                    xa, ya = xa + (hi - ya) * (xb - xa) / (yb - ya), hi
                return xa, ya
            a = clip(x0, y0, x1, y1)
            b = clip(x1, y1, x0, y0)
            d.line([a, b], fill=LINE, width=1)
        c += step  # (the sloped lines cross each upright one a triangle's side apart)
    box(d, LEFT, TOP, RIGHT, BOTTOM, LINE, 2)
    return im


def hexagons():
    im, d = page()
    r = 34
    dx, dy = r * math.sqrt(3), r * 1.5
    row, y = 0, TOP + r
    while y + r <= BOTTOM:
        x = LEFT + dx / 2 + (dx / 2 if row % 2 else 0)
        while x + dx / 2 <= RIGHT:
            pts = [(x + r * math.cos(math.radians(60 * i + 30)), y + r * math.sin(math.radians(60 * i + 30))) for i in range(6)]
            d.polygon(pts, outline=LINE)
            x += dx
        y += dy
        row += 1
    return im


def seyes():
    """French ruled (Seyès): a heavy line every 8 mm, three light ones between, a column every 8 mm, a red margin."""
    im, d = page()
    step = 46
    y = TOP
    while y <= BOTTOM:
        for k in (1, 2, 3):
            if y + k * step / 4 <= BOTTOM:
                hline(d, round(y + k * step / 4), grey=SOFT, width=1)
        hline(d, y, grey=LINE, width=2)
        y += step
    x = N.MARGIN_X
    while x <= RIGHT:
        vline(d, x, TOP, BOTTOM, SOFT, 1)
        x += step
    vline(d, N.MARGIN_X, TOP, BOTTOM, RED, 3)
    return im


def calligraphy():
    """Lettering guides: an ascender, a waist, a base and a descender line to each row, and 55-degree slant lines."""
    im, d = page()
    x_h, gap = 36, 44
    y = TOP + 20
    k = 1 / math.tan(math.radians(55))
    while y + 3 * x_h <= BOTTOM:
        top, bot = y, y + 3 * x_h
        x = LEFT - (bot - top) * k
        while x <= RIGHT:
            a = (max(LEFT, x), bot - (max(LEFT, x) - x) / k)
            b = (min(RIGHT, x + (bot - top) * k), top + max(0, (x + (bot - top) * k - RIGHT)) / k)
            d.line([a, b], fill=SOFT, width=1)
            x += 58
        hline(d, top, grey=SOFT, width=1)
        dashed(d, top + x_h, LEFT, RIGHT, LINE)
        hline(d, top + 2 * x_h, grey=LINE, width=3)
        hline(d, bot, grey=SOFT, width=1)
        y = bot + gap
    return im


def perspective():
    """One-point perspective: a horizon, a vanishing point, rays from it."""
    im, d = page()
    cx, cy = W // 2, 520
    box(d, LEFT, TOP, RIGHT, BOTTOM, LINE, 2)
    for i in range(48):
        a = math.radians(i * 7.5)
        ex, ey = cx + 2000 * math.cos(a), cy + 2000 * math.sin(a)
        # (clipped to the frame by drawing on a cropped layer)
        d.line([(cx, cy), (ex, ey)], fill=SOFT, width=1)
    d.rectangle([0, 0, W, TOP - 1], fill=WHITE)
    d.rectangle([0, BOTTOM + 1, W, H], fill=WHITE)
    d.rectangle([0, 0, LEFT - 1, H], fill=WHITE)
    d.rectangle([RIGHT + 1, 0, W, H], fill=WHITE)
    hline(d, cy, grey=LINE, width=3)
    d.ellipse([cx - 7, cy - 7, cx + 7, cy + 7], fill=RED)
    box(d, LEFT, TOP, RIGHT, BOTTOM, LINE, 2)
    return im


def squares_margin():
    """Maths squares (5 mm) with a margin and a line for the date."""
    im, d = page()
    step = 29
    y = TOP
    while y <= BOTTOM:
        hline(d, y, grey=SOFT, width=1)
        y += step
    x = LEFT
    while x <= RIGHT:
        vline(d, x, TOP, y - step, SOFT, 1)
        x += step
    vline(d, LEFT + 4 * step, TOP, y - step, RED, 3)
    hline(d, TOP + 2 * step, grey=LINE, width=3)
    return im


# ---------------------------------------------------------------- music

def staff(d, y, x0=LEFT, x1=RIGHT, gap=13, grey=LINE):
    for k in range(5):
        hline(d, y + k * gap, x0, x1, grey, 2)
    return y + 4 * gap


def guitar_tab():
    im, d = page()
    y = TOP + 30
    while y + 5 * 18 <= BOTTOM:
        for k in range(6):
            hline(d, y + k * 18, grey=LINE, width=2)
        vline(d, LEFT, y, y + 5 * 18, LINE, 3)
        vline(d, RIGHT, y, y + 5 * 18, LINE, 3)
        for n, letter in enumerate("TAB"):
            words(d, LEFT + 12, y + 14 + n * 24, letter, 24, TEXT, "lm")
        y += 5 * 18 + 62
    return im


def chord_boxes(strings=6, name="Chords"):
    im, d = page()
    cols, rows = (5, 5) if strings == 6 else (6, 5)
    cw = (RIGHT - LEFT) / cols
    ch = (BOTTOM - TOP) / rows
    gw = cw * 0.56
    for r in range(rows):
        for c in range(cols):
            x0 = LEFT + c * cw + (cw - gw) / 2
            y0 = TOP + r * ch + 62
            hline(d, round(y0 - 34), round(x0), round(x0 + gw), SOFT, 2)  # (the chord's name)
            fret_h = (ch - 110) / 5
            for s in range(strings):
                x = round(x0 + s * gw / (strings - 1))
                vline(d, x, round(y0), round(y0 + 5 * fret_h), LINE, 2)
            for f in range(6):
                hline(d, round(y0 + f * fret_h), round(x0), round(x0 + gw), LINE, 5 if f == 0 else 2)
    return im


def grand_staff():
    im, d = page()
    y = TOP + 30
    while y + 150 <= BOTTOM:
        a = staff(d, y)
        b = staff(d, y + 96)
        vline(d, LEFT, y, b, LINE, 4)
        vline(d, RIGHT, y, b, LINE, 2)
        d.arc([LEFT - 30, y, LEFT - 4, b], 90, 270, fill=LINE, width=3)
        _ = a
        y = b + 78
    return im


def lead_sheet():
    """Staves with room above for chords and a line below for the words."""
    im, d = page()
    hline(d, TOP + 20, LEFT, RIGHT - 300, LINE, 2)
    words(d, LEFT, TOP + 26, "Title", 18)
    hline(d, TOP + 20, RIGHT - 260, RIGHT, LINE, 2)
    words(d, RIGHT - 260, TOP + 26, "Key · tempo", 18)
    y = TOP + 120
    while y + 100 <= BOTTOM:
        b = staff(d, y)
        vline(d, LEFT, y, b, LINE, 3)
        vline(d, RIGHT, y, b, LINE, 3)
        for k in (1, 2, 3):
            vline(d, LEFT + k * (RIGHT - LEFT) // 4, y, b, LINE, 2)
        dashed(d, b + 40, LEFT, RIGHT)
        y = b + 108
    return im


def practice_log():
    im, d = page()
    band(d, TOP, TOP + 56, PURPLE, "Practice log")
    cols = [("Date", 150), ("Piece or exercise", 430), ("Tempo", 120), ("Minutes", 120), ("Notes", 0)]
    y0 = TOP + 76
    x = LEFT
    xs = []
    for name, w in cols:
        xs.append(x)
        words(d, x + 8, y0 + 8, name, 20)
        x += w if w else RIGHT - x
    y = y0 + 44
    while y <= BOTTOM:
        hline(d, y, grey=LINE, width=2)
        y += 50
    for x in xs[1:]:
        vline(d, x, y0, y - 50, LINE, 2)
    box(d, LEFT, y0, RIGHT, y - 50, LINE, 2)
    return im


# ---------------------------------------------------------------- games

def sudoku():
    im, d = page()
    size = 432
    for r in range(2):
        for c in range(2):
            x0 = LEFT + 40 + c * (size + 68)
            y0 = TOP + 60 + r * (size + 150)
            cell = size // 9
            for k in range(10):
                heavy = k % 3 == 0
                hline(d, y0 + k * cell, x0, x0 + size, BOX if heavy else LINE, 4 if heavy else 2)
                vline(d, x0 + k * cell, y0, y0 + size, BOX if heavy else LINE, 4 if heavy else 2)
            hline(d, y0 + size + 50, x0, x0 + size, SOFT, 2)
    return im


def noughts():
    im, d = page()
    side, gap = 250, 78
    y = TOP + 40
    while y + side <= BOTTOM:
        x = LEFT + 20
        while x + side <= RIGHT:
            t = side // 3
            for k in (1, 2):
                vline(d, x + k * t, y, y + side, BOX, 5)
                hline(d, y + k * t, x, x + side, BOX, 5)
            x += side + gap
        y += side + gap
    return im


def hangman():
    """Three games of hangman: a gallows to draw on, a blank a letter for the word, the alphabet to cross off."""
    im, d = page()
    third = (BOTTOM - TOP) // 3
    for k in range(3):
        y0 = TOP + k * third + 20
        # the gallows: base, post, beam, its brace and the rope (the rest is drawn a wrong guess at a time)
        gx, gb = LEFT + 40, y0 + 330
        hline(d, gb, gx, gx + 220, BOX, 6)
        vline(d, gx + 60, y0 + 20, gb, BOX, 6)
        hline(d, y0 + 20, gx + 60, gx + 230, BOX, 6)
        d.line([gx + 60, y0 + 80, gx + 120, y0 + 20], fill=BOX, width=5)
        vline(d, gx + 220, y0 + 20, y0 + 70, BOX, 4)
        # the word: a blank a letter
        bx, by = gx + 320, y0 + 120
        for n in range(9):
            hline(d, by, bx + n * 64, bx + n * 64 + 46, LINE, 4)
        words(d, bx, by + 30, "The word", 22, (110, 110, 110))
        # the letters, to cross off
        ax, ay = gx + 320, y0 + 220
        for n, letter in enumerate("ABCDEFGHIJKLMNOPQRSTUVWXYZ"):
            row, col = divmod(n, 13)
            words(d, ax + col * 48, ay + row * 56, letter, 30, (120, 120, 120))
        if k < 2:
            hline(d, TOP + (k + 1) * third, LEFT, RIGHT, LINE, 2)
    return im


def dots_boxes():
    im, d = page()
    step = 62
    y = TOP + 30
    while y <= BOTTOM - 110:
        x = LEFT + 20
        while x <= RIGHT - 10:
            d.ellipse([x - 5, y - 5, x + 5, y + 5], fill=BOX)
            x += step
        y += step
    hline(d, BOTTOM - 20, LEFT, LEFT + 380, LINE, 2)
    words(d, LEFT, BOTTOM - 14, "Player 1", 18)
    hline(d, BOTTOM - 20, RIGHT - 380, RIGHT, LINE, 2)
    words(d, RIGHT - 380, BOTTOM - 14, "Player 2", 18)
    return im


def score_sheet():
    im, d = page()
    band(d, TOP, TOP + 56, TEAL, "Scores")
    cols = 6
    y0 = TOP + 76
    first = 200
    cw = (RIGHT - LEFT - first) / cols
    rows = 22
    rh = (BOTTOM - y0) / (rows + 2)
    for r in range(rows + 3):
        y = round(y0 + r * rh)
        hline(d, y, grey=BOX if r in (1, rows + 1) else LINE, width=3 if r in (1, rows + 1) else 2)
    for c in range(cols + 1):
        vline(d, round(LEFT + first + c * cw), y0, round(y0 + (rows + 2) * rh), LINE, 2)
    vline(d, LEFT, y0, round(y0 + (rows + 2) * rh), LINE, 2)
    words(d, LEFT + 10, y0 + rh / 2, "Round", 20, TEXT, "lm")
    words(d, LEFT + 10, y0 + (rows + 1.5) * rh, "Total", 22, (70, 70, 70), "lm")
    for r in range(rows):
        words(d, LEFT + 10, y0 + (r + 1.5) * rh, str(r + 1), 18, TEXT, "lm")
    return im


def battleships():
    im, d = page()
    size = 450
    for n, name in enumerate(("My ships", "My shots")):
        x0 = LEFT + 50 + n * (size + 60)
        y0 = TOP + 90
        cell = size // 10
        words(d, x0, y0 - 76, name, 26, (70, 70, 70))
        for k in range(11):
            hline(d, y0 + k * cell, x0, x0 + size, LINE, 2)
            vline(d, x0 + k * cell, y0, y0 + size, LINE, 2)
        for k in range(10):
            words(d, x0 + k * cell + cell // 2, y0 - 8, "ABCDEFGHIJ"[k], 18, TEXT, "mb")
            words(d, x0 - 8, y0 + k * cell + cell // 2, str(k + 1), 18, TEXT, "rm")
    y = TOP + 90 + size + 70
    words(d, LEFT + 50, y, "Fleet", 22, (70, 70, 70))
    for n, (name, length) in enumerate((("Carrier", 5), ("Battleship", 4), ("Cruiser", 3), ("Submarine", 3), ("Destroyer", 2))):
        yy = y + 50 + n * 58
        words(d, LEFT + 50, yy + 20, name, 20, TEXT, "lm")
        for k in range(length):
            box(d, LEFT + 230 + k * 44, yy, LEFT + 270 + k * 44, yy + 40, LINE, 2)
    y2 = y + 50 + 5 * 58 + 20
    while y2 <= BOTTOM:
        hline(d, y2, grey=SOFT, width=2)
        y2 += 46
    return im


# ---------------------------------------------------------------- work

def kanban():
    im, d = page()
    names = (("To do", YELLOW), ("Doing", TEAL), ("Done", GREEN))
    gap = 18
    cw = (RIGHT - LEFT - 2 * gap) / 3
    for n, (name, colour) in enumerate(names):
        x0 = round(LEFT + n * (cw + gap))
        band(d, TOP, TOP + 60, colour, name, x0, round(x0 + cw))
        box(d, x0, TOP, round(x0 + cw), BOTTOM, LINE, 2)
    return im


def phones():
    """Three phone screens to sketch an app on, notes under each."""
    im, d = page()
    pw, ph, gap = 290, 620, 40
    x = (W - 3 * pw - 2 * gap) // 2
    for n in range(3):
        x0 = x + n * (pw + gap)
        d.rounded_rectangle([x0, TOP + 20, x0 + pw, TOP + 20 + ph], radius=34, outline=BOX, width=4)
        d.rounded_rectangle([x0 + 100, TOP + 34, x0 + pw - 100, TOP + 48], radius=7, fill=SOFT)
        y = TOP + ph + 80
        while y <= BOTTOM:
            hline(d, y, x0, x0 + pw, LINE, 2)
            y += 46
    return im


def browser():
    im, d = page()
    d.rounded_rectangle([LEFT, TOP, RIGHT, TOP + 780], radius=18, outline=BOX, width=4)
    hline(d, TOP + 70, grey=BOX, width=3)
    for k in range(3):
        d.ellipse([LEFT + 24 + k * 34, TOP + 24, LEFT + 46 + k * 34, TOP + 46], outline=BOX, width=3)
    d.rounded_rectangle([LEFT + 150, TOP + 18, RIGHT - 30, TOP + 52], radius=17, outline=LINE, width=2)
    y = TOP + 840
    while y <= BOTTOM:
        hline(d, y, grey=LINE, width=2)
        y += 46
    return im


def swot():
    im, d = page()
    names = (("Strengths", GREEN), ("Weaknesses", ROSE), ("Opportunities", TEAL), ("Threats", YELLOW))
    mx, my = (LEFT + RIGHT) // 2, (TOP + BOTTOM) // 2
    cells = ((LEFT, TOP, mx - 9, my - 9), (mx + 9, TOP, RIGHT, my - 9), (LEFT, my + 9, mx - 9, BOTTOM), (mx + 9, my + 9, RIGHT, BOTTOM))
    for (name, colour), (x0, y0, x1, y1) in zip(names, cells):
        band(d, y0, y0 + 56, colour, name, x0, x1)
        box(d, x0, y0, x1, y1, LINE, 2)
    return im


def timeline():
    """A project's weeks across, its tasks down."""
    im, d = page()
    band(d, TOP, TOP + 56, PURPLE, "Project timeline")
    y0, first, weeks = TOP + 76, 330, 12
    cw = (RIGHT - LEFT - first) / weeks
    rows = 24
    rh = (BOTTOM - y0) / (rows + 1)
    for r in range(rows + 2):
        hline(d, round(y0 + r * rh), grey=BOX if r == 1 else LINE, width=3 if r == 1 else 2)
    vline(d, LEFT, y0, BOTTOM, LINE, 2)
    for c in range(weeks + 1):
        vline(d, round(LEFT + first + c * cw), y0, BOTTOM, LINE, 2)
        if c < weeks:
            words(d, LEFT + first + (c + 0.5) * cw, y0 + rh / 2, str(c + 1), 18, TEXT, "mm")
    words(d, LEFT + 10, y0 + rh / 2, "Task · week", 20, TEXT, "lm")
    return im


def one_to_one():
    im, d = page()
    band(d, TOP, TOP + 56, TEAL, "One to one")
    hline(d, TOP + 110, LEFT, LEFT + 420, LINE, 2)
    words(d, LEFT, TOP + 116, "With", 18)
    hline(d, TOP + 110, RIGHT - 300, RIGHT, LINE, 2)
    words(d, RIGHT - 300, TOP + 116, "Date", 18)
    y = TOP + 180
    for name, lines in (("Since last time", 4), ("To talk about", 7), ("Decisions", 4), ("To do before next time", 5)):
        words(d, LEFT, y, name, 24, (70, 70, 70))
        y += 44
        for _k in range(lines):
            y += 46
            hline(d, y, grey=LINE, width=2)
        y += 44
    return im


# ---------------------------------------------------------------- school

def comic():
    im, d = page()
    g = 18
    rows = ((2, 380), (3, 380), (1, 0))
    y = TOP
    for n, h in rows:
        y1 = BOTTOM if not h else y + h
        cw = (RIGHT - LEFT - (n - 1) * g) / n
        for k in range(n):
            x0 = round(LEFT + k * (cw + g))
            box(d, x0, y, round(x0 + cw), y1, BOX, 4)
        y = y1 + g
    return im


def timetable():
    im, d = page()
    band(d, TOP, TOP + 56, YELLOW, "Timetable")
    days = ("Mon", "Tue", "Wed", "Thu", "Fri")
    y0, first, rows = TOP + 76, 130, 9
    cw = (RIGHT - LEFT - first) / len(days)
    rh = (BOTTOM - y0 - 50) / rows
    hline(d, y0, grey=LINE)
    for r in range(rows + 1):
        hline(d, round(y0 + 50 + r * rh), grey=BOX if r == 0 else LINE, width=3 if r == 0 else 2)
    vline(d, LEFT, y0, BOTTOM, LINE, 2)
    for c in range(len(days) + 1):
        vline(d, round(LEFT + first + c * cw), y0, BOTTOM, LINE, 2)
        if c < len(days):
            words(d, LEFT + first + (c + 0.5) * cw, y0 + 25, days[c], 22, (70, 70, 70), "mm")
    words(d, LEFT + 10, y0 + 25, "Time", 20, TEXT, "lm")
    return im


def lab_report():
    im, d = page()
    band(d, TOP, TOP + 56, GREEN, "Experiment")
    y = TOP + 90
    for name, lines, sketch in (("Question", 2, False), ("What I think will happen", 2, False), ("What I need", 3, False),
                                ("What I did", 4, False), ("What happened", 0, True), ("What I learned", 3, False)):
        words(d, LEFT, y, name, 24, (70, 70, 70))
        y += 40
        if sketch:
            box(d, LEFT, y + 6, RIGHT, y + 240, LINE, 2)
            y += 240
        for _k in range(lines):
            y += 44
            hline(d, y, grey=LINE, width=2)
        y += 36
    return im


def book_report():
    im, d = page()
    band(d, TOP, TOP + 56, ROSE, "Book report")
    y = TOP + 110
    for name in ("Title", "Author"):
        hline(d, y, LEFT + 110, RIGHT, LINE, 2)
        words(d, LEFT, y - 6, name, 22, TEXT, "lb")
        y += 60
    words(d, LEFT, y, "Stars", 22)
    for k in range(5):
        cx, cy, r = LEFT + 140 + k * 62, y + 14, 24
        pts = []
        for i in range(10):
            rr = r if i % 2 == 0 else r * 0.42
            a = math.radians(-90 + i * 36)
            pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
        d.polygon(pts, outline=BOX)
    y += 76
    for name, lines in (("Who is in it", 3), ("What happens", 6), ("My favourite part", 4), ("Who should read it", 2)):
        words(d, LEFT, y, name, 24, (70, 70, 70))
        y += 40
        for _k in range(lines):
            y += 44
            hline(d, y, grey=LINE, width=2)
        y += 36
    return im


def spelling():
    """Look, cover, write, check: a word and three tries."""
    im, d = page()
    band(d, TOP, TOP + 56, TEAL, "Spelling")
    names = ("Word", "Try 1", "Try 2", "Try 3")
    y0 = TOP + 76
    cw = (RIGHT - LEFT) / 4
    rows = 16
    rh = (BOTTOM - y0 - 50) / rows
    for c in range(5):
        vline(d, round(LEFT + c * cw), y0, BOTTOM, LINE, 2)
        if c < 4:
            words(d, LEFT + (c + 0.5) * cw, y0 + 25, names[c], 22, (70, 70, 70), "mm")
    hline(d, y0, grey=LINE)
    for r in range(rows + 1):
        hline(d, round(y0 + 50 + r * rh), grey=BOX if r == 0 else LINE, width=3 if r == 0 else 2)
    return im


# (slug, name, tab tint, tab edge, [(paper's name, how it's made, where its tile is cut from)])
PACKS = [
    # (Grids and guides is gone (the owner, 2026-12-01): its isometric grid and dots and maths squares are GZreader's own now,
    # in Paper's Grids and dots; hexagons, French ruled, lettering guides and perspective are still drawn by the functions above)
    ("music", "Music", "#FBE3F4", "#D43F9C", [
        # (GZreader's own music paper, in this pack rather than Paper's Layouts: the owner, 2026-12-01. A Kindle draws it;
        # the pack names it, with a tile for the hub's page)
        ("Music", "builtin:music", (60, 90)),
        ("Guitar tab", guitar_tab, (60, 100)),
        ("Chord boxes", lambda: chord_boxes(6), (60, 90)),
        ("Ukulele chords", lambda: chord_boxes(4), (60, 90)),
        ("Piano staves", grand_staff, (20, 100)),
        ("Lead sheet", lead_sheet, (60, 180)),
        ("Practice log", practice_log, (60, 90)),
    ]),
    ("games", "Games", "#FFF6C9", "#D9A400", [
        ("Hangman", hangman, (60, 100)),
        ("Sudoku grids", sudoku, (100, 140)),
        ("Noughts and crosses", noughts, (80, 120)),
        ("Dots and boxes", dots_boxes, (60, 100)),
        ("Score sheet", score_sheet, (60, 90)),
        ("Battleships", battleships, (90, 110)),
    ]),
    # (Work and School are gone: the owner, 2026-12-01. Their pages' drawing is still above, should one come back)
]


def png_bytes(im):
    import io
    out = io.BytesIO()
    im.convert("RGB").quantize(24, method=N.Image.Quantize.MEDIANCUT, dither=N.Image.Dither.NONE).save(out, format="PNG", optimize=True)
    return out.getvalue()


def file_id(data):
    return hashlib.sha256(data).hexdigest()[:16]


def build(old):
    """The index and its files. `old`: the index and files written before (kept as they are for papers already there)."""
    files, packs = {}, []
    old_items = {}
    for p in (old[0] or {}).get("packs", []):
        for it in p["items"]:
            old_items[(p["slug"], it["name"])] = it
    for slug, name, tint, edge, papers in PACKS:
        items = []
        for paper, make, at in papers:
            if isinstance(make, str) and make.startswith("builtin:"):
                ref = make[len("builtin:"):]
                from PIL import Image
                with Image.open(os.path.join(ROOT, "plugins", "gzreader.koplugin", "notepaper", ref + ".png")) as page:
                    small = png_bytes(N.tile(page.convert("RGB"), False, at))
                files[file_id(small) + ".png"] = small
                items.append({"id": file_id(make.encode()), "name": paper, "type": "builtin", "ref": ref, "w": W, "h": H, "tile": file_id(small)})
                continue
            was = old_items.get((slug, paper))
            if was and was["id"] + ".png" in old[1] and was.get("tile", "") + ".png" in old[1]:
                files[was["id"] + ".png"] = old[1][was["id"] + ".png"]
                files[was["tile"] + ".png"] = old[1][was["tile"] + ".png"]
                items.append(was)
                continue
            im = make()
            data = png_bytes(im)
            small = png_bytes(N.tile(im, False, at))
            files[file_id(data) + ".png"] = data
            files[file_id(small) + ".png"] = small
            items.append({"id": file_id(data), "name": paper, "type": "png", "w": W, "h": H, "tile": file_id(small)})
        packs.append({"slug": slug, "name": name, "tint": tint, "edge": edge, "items": items})
    return {"version": 1, "packs": packs}, files


def read(out):
    try:
        with open(os.path.join(out, "index.json"), encoding="utf-8") as f:
            index = json.load(f)
    except (OSError, ValueError):
        return None, {}
    files = {}
    folder = os.path.join(out, "files")
    for name in os.listdir(folder) if os.path.isdir(folder) else []:
        with open(os.path.join(folder, name), "rb") as f:
            files[name] = f.read()
    return index, files


def write(out, index, files):
    os.makedirs(os.path.join(out, "files"), exist_ok=True)
    for name in os.listdir(os.path.join(out, "files")):
        if name not in files:
            os.remove(os.path.join(out, "files", name))
    for name, data in files.items():
        with open(os.path.join(out, "files", name), "wb") as f:
            f.write(data)
    with open(os.path.join(out, "index.json"), "w", encoding="utf-8") as f:
        json.dump(index, f, indent=1, ensure_ascii=False)
        f.write("\n")


def main():
    old = (None, {}) if "--force" in sys.argv else read(OUTS[0])
    index, files = build(old)
    for out in OUTS:
        write(out, index, files)
    total = sum(len(v) for v in files.values())
    print("papers:", ", ".join("%s %d" % (p["name"], len(p["items"])) for p in index["packs"]), "· %d kB" % (total // 1024))


if __name__ == "__main__":
    main()
