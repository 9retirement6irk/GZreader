#!/usr/bin/env python3
"""tools/gzreader/emulator/make_video.py --edit: which screen a caption is read on."""
import argparse, os, sys, tempfile

sys.dont_write_bytecode = True  # (no __pycache__ next to make_video.py)

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "emulator"))
try:
    import make_video  # noqa: E402
except ImportError as e:  # (PIL missing: nothing to test with)
    print("make_video tests skipped:", e)
    print("0 passed")
    sys.exit(0)

passed = failed = 0


def check(cond, what):
    global passed, failed
    if cond:
        passed += 1
        print("  ok   " + what)
    else:
        failed += 1
        print("  FAIL " + what)


def segs_of(lines):
    d = tempfile.mkdtemp()
    with open(os.path.join(d, "events.tsv"), "w") as f:
        f.write("\n".join("\t".join(str(x) for x in l) for l in lines) + "\n")
    a = argparse.Namespace(edit=True, speed=1.0, max_hold=2.5, min_hold=0.12)
    segs, _chapters = make_video.segments([d], a)
    return segs


# a caption, a story opened (up 9 s), then the screen closed back at Home before the next chapter
segs = segs_of([
    (0.0, "size", 1860, 2480), (0.5, "frame", 1), (1.0, "start"),
    (2.0, "chapter", "paper", "The Daily Paper", "Your feeds"),
    (3.0, "frame", 2),
    (10.0, "caption", "Tap a story to read all of it; with an AI key, each one is summed up for you"),
    (11.0, "frame", 3),       # the story
    (20.0, "frame", 4),       # Home again
    (22.0, "chapter", "games", "Game Board", "Puzzles"),
    (23.0, "end"),
])
cap = [s for s in segs if s.kind == "screen" and s.caption.startswith("Tap a story")]
story = next(s for s in cap if s.n == 3)
home = next(s for s in cap if s.n == 4)
need = 1.8 + 0.32 * len(cap[0].caption.split())
check(story.dur >= need - sum(s.dur for s in cap if s is not story) - 1e-6,
      "the caption's reading time goes to the screen up longest (the story)")
check(home.dur <= 0.8, "the screen closing again after it stays brief (%.2f s)" % home.dur)
check(sum(s.dur for s in cap) >= need - 1e-6, "the caption is up long enough to read")

# one screen only: it holds the caption
segs = segs_of([
    (0.0, "size", 1860, 2480), (0.5, "frame", 1), (1.0, "start"),
    (2.0, "caption", "Home: the book you're reading"),
    (2.5, "frame", 2),
    (3.0, "end"),
])
cap = [s for s in segs if s.kind == "screen" and s.caption]
check(sum(s.dur for s in cap) >= 1.8 + 0.32 * 5 - 1e-6, "a short stretch is held long enough to read")

print("%d passed" % passed if not failed else "%d FAILED, %d passed" % (failed, passed))
sys.exit(1 if failed else 0)
