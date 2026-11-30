#!/usr/bin/env python3
"""A video from a tour run with GZ_EMU_VIDEO=1:

    make_video.py <out>/video <video.mp4> [--speed 1] [--max-hold 2.5] [--min-hold 0.12] [--width 720]

Each frame the panel showed stays on screen for as long as it did in the
emulator, but at least --min-hold and at most --max-hold seconds (qemu is
slower than a Kindle, and a tour waits for things in between), divided by
--speed. A tap or hold shows a ring where the finger went, a swipe a line.
Frames come from <out>/video/f<n>.png and events.tsv (time, kind, …)."""
import argparse, os, subprocess, sys
from PIL import Image, ImageDraw

FPS = 30
TOUCH_SECONDS = 0.45   # how long a tap's ring shows


def read_events(folder):
    frames, touches, size = [], [], None
    with open(os.path.join(folder, "events.tsv")) as f:
        for line in f:
            p = line.rstrip("\n").split("\t")
            if len(p) < 2:
                continue
            t, kind = float(p[0]), p[1]
            if kind == "frame":
                frames.append((t, int(p[2])))
            elif kind in ("tap", "hold"):
                touches.append((t, kind, int(p[2]), int(p[3])))
            elif kind == "swipe":
                touches.append((t, kind, int(p[2]), int(p[3]), int(p[4]), int(p[5])))
            elif kind == "size":
                size = (int(p[2]), int(p[3]))
    return frames, touches, size


def timeline(frames, touches, speed, min_hold, max_hold):
    """[(frame number, seconds on screen, [touches drawn on it])] in video time."""
    out = []
    for i, (t, n) in enumerate(frames):
        nxt = frames[i + 1][0] if i + 1 < len(frames) else t + max_hold
        hold = min(max(nxt - t, min_hold), max_hold) / speed
        # a touch made while this frame was on screen shows on it (the panel hadn't changed yet)
        mine = [tc for tc in touches if t <= tc[0] < nxt]
        out.append((n, hold, mine))
    return out


def draw_touch(img, tc, scale):
    d = ImageDraw.Draw(img, "RGBA")
    r = int(34 * scale)
    if tc[1] == "swipe":
        x1, y1, x2, y2 = [int(v * scale) for v in tc[2:6]]
        d.line((x1, y1, x2, y2), fill=(230, 60, 40, 200), width=max(3, int(8 * scale)))
        d.ellipse((x2 - r // 2, y2 - r // 2, x2 + r // 2, y2 + r // 2), fill=(230, 60, 40, 200))
        return
    x, y = int(tc[2] * scale), int(tc[3] * scale)
    d.ellipse((x - r, y - r, x + r, y + r), outline=(230, 60, 40, 230), width=max(3, int(6 * scale)),
              fill=(230, 60, 40, 60 if tc[1] == "tap" else 110))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("folder")
    ap.add_argument("out")
    ap.add_argument("--speed", type=float, default=1.0)
    ap.add_argument("--max-hold", type=float, default=2.5)
    ap.add_argument("--min-hold", type=float, default=0.12)
    ap.add_argument("--width", type=int, default=720)
    ap.add_argument("--crf", type=int, default=23)
    a = ap.parse_args()

    frames, touches, size = read_events(a.folder)
    if not frames:
        sys.exit("no frames in " + a.folder + " (was the tour run with GZ_EMU_VIDEO=1?)")
    first = Image.open(os.path.join(a.folder, "f%05d.png" % frames[0][1]))
    w0, h0 = first.size
    scale = a.width / w0
    W, H = a.width - a.width % 2, int(h0 * scale) - int(h0 * scale) % 2

    ff = subprocess.Popen(["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24",
                           "-s", "%dx%d" % (W, H), "-r", str(FPS), "-i", "-",
                           "-c:v", "libx264", "-preset", "veryfast", "-crf", str(a.crf),
                           "-pix_fmt", "yuv420p", "-movflags", "+faststart", a.out], stdin=subprocess.PIPE)
    total, carry = 0, 0.0
    for n, hold, mine in timeline(frames, touches, a.speed, a.min_hold, a.max_hold):
        base = Image.open(os.path.join(a.folder, "f%05d.png" % n)).convert("RGB").resize((W, H), Image.LANCZOS)
        carry += hold * FPS
        count = int(carry)
        carry -= count
        marked = None
        if mine:
            marked = base.copy()
            for tc in mine:
                draw_touch(marked, tc, scale)
        ring = int(TOUCH_SECONDS * FPS / a.speed)
        for k in range(count):
            img = marked if (marked is not None and k < ring) else base
            ff.stdin.write(img.tobytes())
        total += count
    ff.stdin.close()
    if ff.wait() != 0:
        sys.exit("ffmpeg failed")
    print("%s: %.1f s, %d frames from %d screens" % (a.out, total / FPS, total, len(frames)))


if __name__ == "__main__":
    main()
