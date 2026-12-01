#!/usr/bin/env python3
"""A video from tours recorded with GZ_EMU_VIDEO=1 (or the hub's browser
recording, hub_video.py), one folder after another:

    make_video.py <folder> [<folder> …] <video.mp4> [--edit] [--speed 1] [--max-hold 2.5] [--min-hold 0.12] [--width 720]

Each folder has f<n>.png frames and events.tsv (time, kind, …): frame,
tap / hold / swipe (a ring where the finger or pen went), and, for an edited
video, start (what came before is left out), chapter (id, title, subtitle:
a title card), caption (the words beside the screen until the next one),
hold (seconds: the screen stays at least that long), device (kindle or
browser: what the screen is drawn in), end.

Plain: the screens alone, --width wide. --edit: 1920 × 1080, the screen in a
Kindle's bezel (or a browser window) on the left, the chapter and caption on
the right, a title card for each chapter, and --intro / --outro cards.

A screen stays up as long as it did in the emulator, but at least --min-hold
and at most --max-hold seconds (qemu is slower than a Kindle), divided by
--speed; a caption stays long enough to read."""
import argparse, os, subprocess, sys, textwrap
from PIL import Image, ImageDraw, ImageFont, ImageFilter

FPS = 30
TOUCH_SECONDS = 0.5
VW, VH = 1920, 1080
PAPER = (244, 239, 230)
INK = (38, 34, 30)
SOFT = (120, 110, 100)
ACCENT = (178, 58, 42)


def font(names, size):
    for n in names:
        for d in ("/usr/share/fonts/opentype/inter/", "/usr/share/fonts/truetype/google-fonts/ofl/crimsontext/",
                  "/usr/share/fonts/truetype/dejavu/"):
            p = os.path.join(d, n)
            if os.path.exists(p):
                return ImageFont.truetype(p, size)
    return ImageFont.load_default()


TITLE = lambda s: font(["CrimsonText-SemiBold.ttf", "DejaVuSerif-Bold.ttf"], s)
SERIF = lambda s: font(["CrimsonText-Regular.ttf", "DejaVuSerif.ttf"], s)
SANS = lambda s: font(["Inter-Regular.otf", "DejaVuSans.ttf"], s)
SANS_B = lambda s: font(["Inter-SemiBold.otf", "DejaVuSans-Bold.ttf"], s)


def read_events(folder):
    ev = []
    with open(os.path.join(folder, "events.tsv")) as f:
        for line in f:
            p = line.rstrip("\n").split("\t")
            if len(p) >= 2:
                ev.append((float(p[0]), p[1], p[2:]))
    return ev


class Seg:
    """A stretch of the video: a screen (folder, frame, caption, chapter) or a card."""
    def __init__(self, kind, **kw):
        self.kind, self.dur, self.min, self.touches = kind, 0.0, 0.0, []
        self.__dict__.update(kw)


def segments(folders, a):
    segs, chapters = [], []
    caption, chapter, device = "", None, "kindle"
    for folder in folders:
        ev = read_events(folder)
        started = not a.edit or not any(k == "start" for _t, k, _p in ev)
        last_t, pre = None, None
        for t, kind, p in ev:
            if kind == "start":
                started = True
            if kind == "device":
                device = p[0]
            if not started:
                if kind == "frame":
                    pre = (folder, int(p[0]))    # (the screen as the recording starts)
                continue
            if kind == "frame" or (kind == "start" and pre is not None):
                folder_frame = (folder, int(p[0])) if kind == "frame" else pre
                if segs and segs[-1].kind == "screen" and last_t is not None:
                    segs[-1].dur, segs[-1].real = min(max(t - last_t, a.min_hold), a.max_hold) / a.speed, t - last_t
                segs.append(Seg("screen", folder=folder_frame[0], n=folder_frame[1], caption=caption, chapter=chapter, device=device))
                last_t = t
            elif kind == "chapter" and a.edit:
                chapter = {"id": p[0], "title": p[1], "sub": p[2] if len(p) > 2 else ""}
                chapters.append(chapter)
                if segs and segs[-1].kind == "screen" and last_t is not None:
                    segs[-1].dur, segs[-1].real = min(max(t - last_t, a.min_hold), a.max_hold) / a.speed, t - last_t
                segs.append(Seg("card", chapter=chapter, dur=2.6))
                last = next((s for s in reversed(segs) if s.kind == "screen"), None)
                caption = ""
                if last:   # the screen again after the card (its new chapter)
                    segs.append(Seg("screen", folder=last.folder, n=last.n, caption="", chapter=chapter, device=device))
                    last_t = t
            elif kind == "caption" and a.edit:
                caption = p[0]
                last = next((s for s in reversed(segs) if s.kind == "screen"), None)
                if last:
                    if segs[-1].kind == "screen" and last_t is not None:
                        segs[-1].dur, segs[-1].real = min(max(t - last_t, a.min_hold), a.max_hold) / a.speed, t - last_t
                    segs.append(Seg("screen", folder=last.folder, n=last.n, caption=caption, chapter=chapter, device=device))
                    last_t = t
            elif kind == "hold" and a.edit:
                last = next((s for s in reversed(segs) if s.kind == "screen"), None)
                if last:
                    last.min = max(last.min, float(p[0]))
            elif kind in ("tap", "hold", "swipe", "pen"):
                last = next((s for s in reversed(segs) if s.kind == "screen"), None)
                if last:
                    last.touches.append((kind, [int(float(v)) for v in p[:4]]))
            elif kind == "end":
                break
        if segs and segs[-1].kind == "screen" and segs[-1].dur == 0:
            segs[-1].dur = a.max_hold / a.speed
    # each caption long enough to read: its last screen holds the rest
    if a.edit:
        i = 0
        while i < len(segs):
            if segs[i].kind != "screen" or not segs[i].caption:
                i += 1
                continue
            j = i
            while j + 1 < len(segs) and segs[j + 1].kind == "screen" and segs[j + 1].caption == segs[i].caption:
                j += 1
            # (the screen that was up longest while the caption was gets the time to read;
            # the ones after it are mostly the screen closing again, back at Home: brief)
            k = max(range(i, j + 1), key=lambda m: (getattr(segs[m], "real", 0), m))
            for m in range(k + 1, j + 1):
                segs[m].dur, segs[m].min = min(segs[m].dur, 0.8), min(segs[m].min, 0.8)
            need = 1.8 + 0.32 * len(segs[i].caption.split())
            have = sum(max(s.dur, s.min) for s in segs[i:j + 1])
            if have < need:
                segs[k].min = max(segs[k].min, segs[k].dur + need - have)
            i = j + 1
    for s in segs:
        s.dur = max(s.dur, s.min)
    return segs, chapters


# ---------------------------------------------------------------- drawing
def ring(img, touches, scale, ox, oy):
    d = ImageDraw.Draw(img, "RGBA")
    r = max(14, int(34 * scale * 2))
    for kind, v in touches:
        if kind == "swipe" and len(v) >= 4:
            x1, y1 = ox + int(v[0] * scale), oy + int(v[1] * scale)
            x2, y2 = ox + int(v[2] * scale), oy + int(v[3] * scale)
            d.line((x1, y1, x2, y2), fill=ACCENT + (200,), width=6)
            continue
        if len(v) < 2:
            continue
        x, y = ox + int(v[0] * scale), oy + int(v[1] * scale)
        d.ellipse((x - r, y - r, x + r, y + r), outline=ACCENT + (235,), width=5,
                  fill=ACCENT + (50 if kind == "tap" else 100,))


def kindle(screen, box_h):
    """The screen in a Scribe-like bezel, box_h tall: (picture with alpha, screen's scale, screen's offset)."""
    sw, sh = screen.size
    bez_side, bez_top, bez_wide = 0.05, 0.045, 0.16   # (the Scribe's wide side for holding)
    scale = box_h / (sh * (1 + 2 * bez_top))
    w = int(sw * scale * (1 + bez_side + bez_wide))
    h = int(box_h)
    ox, oy = int(sw * scale * bez_side), int(sh * scale * bez_top)
    out = Image.new("RGBA", (w + 40, h + 40), (0, 0, 0, 0))
    sh_ = Image.new("RGBA", out.size, (0, 0, 0, 0))
    ImageDraw.Draw(sh_).rounded_rectangle((22, 28, w + 18, h + 24), 46, fill=(0, 0, 0, 90))
    out.alpha_composite(sh_.filter(ImageFilter.GaussianBlur(14)))
    d = ImageDraw.Draw(out)
    d.rounded_rectangle((10, 10, w + 10, h + 10), 44, fill=(58, 56, 54, 255))
    d.rounded_rectangle((14, 14, w + 6, h + 6), 41, outline=(84, 82, 79, 255), width=2)
    s = screen.convert("RGB").resize((int(sw * scale), int(sh * scale)), Image.LANCZOS)
    out.paste(s, (10 + ox, 10 + oy))
    return out, scale, (10 + ox, 10 + oy)


def browser(screen, box_w, box_h):
    sw, sh = screen.size
    bar = 44
    scale = min(box_w / sw, (box_h - bar) / sh)
    w, h = int(sw * scale), int(sh * scale) + bar
    out = Image.new("RGBA", (w + 40, h + 40), (0, 0, 0, 0))
    sh_ = Image.new("RGBA", out.size, (0, 0, 0, 0))
    ImageDraw.Draw(sh_).rounded_rectangle((22, 28, w + 18, h + 24), 14, fill=(0, 0, 0, 80))
    out.alpha_composite(sh_.filter(ImageFilter.GaussianBlur(12)))
    d = ImageDraw.Draw(out)
    d.rounded_rectangle((10, 10, w + 10, h + 10), 12, fill=(232, 228, 222, 255))
    for k, c in enumerate(((236, 106, 94), (244, 191, 79), (98, 197, 84))):
        d.ellipse((30 + 22 * k, 26, 44 + 22 * k, 40), fill=c + (255,))
    d.rounded_rectangle((110, 20, w - 30, 44), 8, fill=(255, 255, 255, 255))
    d.text((124, 23), "hub.example.com", font=SANS(16), fill=SOFT)
    out.paste(screen.convert("RGB").resize((w, int(sh * scale)), Image.LANCZOS), (10, 10 + bar))
    return out, scale, (10, 10 + bar)


def wrap(d, text, f, width):
    words, lines, cur = text.split(), [], ""
    for w in words:
        t = (cur + " " + w).strip()
        if d.textlength(t, font=f) <= width:
            cur = t
        else:
            lines.append(cur)
            cur = w
    if cur:
        lines.append(cur)
    return lines


def background():
    bg = Image.new("RGB", (VW, VH), PAPER)
    return bg


def screen_frame(seg, chapters, cache):
    key = (seg.folder, seg.n, seg.device)
    if key not in cache:
        cache.clear()
        cache[key] = Image.open(os.path.join(seg.folder, "f%05d.png" % seg.n))
    shot = cache[key]
    bg = background()
    if seg.device == "browser":
        dev, scale, (sx, sy) = browser(shot, 1150, 980)
    else:
        dev, scale, (sx, sy) = kindle(shot, 1000)
    x0, y0 = 70, (VH - dev.height) // 2
    bg.paste(dev, (x0, y0), dev)
    # the words: chapter, caption, where we are
    tx = x0 + dev.width + 60
    tw = VW - tx - 80
    d = ImageDraw.Draw(bg)
    ch = seg.chapter
    if ch:
        num = next((i for i, c in enumerate(chapters) if c is ch), 0) + 1
        d.text((tx, 150), ("%02d" % num) + "  " + ch["title"].upper(), font=SANS_B(26), fill=ACCENT)
        d.line((tx, 196, tx + 90, 196), fill=ACCENT, width=3)
    if seg.caption:
        f = SERIF(54)
        y = 240
        for line in wrap(d, seg.caption, f, tw):
            d.text((tx, y), line, font=f, fill=INK)
            y += 68
    # the chapters along the foot
    fy = VH - 110
    fx = tx
    for c in chapters:
        on = c is ch
        label = c["title"]
        f = SANS_B(19) if on else SANS(19)
        wlen = d.textlength(label, font=f)
        if fx + wlen > VW - 60:
            fy += 32
            fx = tx
        d.text((fx, fy), label, font=f, fill=ACCENT if on else SOFT)
        fx += wlen + 22
    marked = None
    if seg.touches:
        marked = bg.copy()
        ring(marked, seg.touches, scale, x0 + sx, y0 + sy)
    return bg, marked


def card(title, sub, number=None, kicker=None):
    bg = background()
    d = ImageDraw.Draw(bg)
    y = 380
    if kicker:
        d.text((160, y - 70), kicker.upper(), font=SANS_B(30), fill=ACCENT)
    elif number is not None:
        d.text((160, y - 70), "%02d" % number, font=SANS_B(30), fill=ACCENT)
    f = TITLE(120)
    for line in wrap(d, title, f, VW - 320):
        d.text((160, y), line, font=f, fill=INK)
        y += 132
    d.line((160, y + 26, 300, y + 26), fill=ACCENT, width=4)
    f2 = SERIF(50)
    y += 60
    for line in wrap(d, sub, f2, VW - 320):
        d.text((160, y), line, font=f2, fill=SOFT)
        y += 64
    return bg


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="+")
    ap.add_argument("--edit", action="store_true")
    ap.add_argument("--speed", type=float, default=1.0)
    ap.add_argument("--max-hold", type=float, default=2.5)
    ap.add_argument("--min-hold", type=float, default=0.12)
    ap.add_argument("--width", type=int, default=720)
    ap.add_argument("--crf", type=int, default=21)
    ap.add_argument("--intro", default="")
    ap.add_argument("--intro-sub", default="")
    ap.add_argument("--outro", default="")
    ap.add_argument("--outro-sub", default="")
    a = ap.parse_args()
    *folders, out = a.paths
    segs, chapters = segments(folders, a)
    if not any(s.kind == "screen" for s in segs):
        sys.exit("no frames (were the tours recorded with GZ_EMU_VIDEO=1?)")

    if a.edit:
        W, H = VW, VH
    else:
        first = Image.open(os.path.join(segs[0].folder, "f%05d.png" % segs[0].n))
        W = a.width - a.width % 2
        H = int(first.height * W / first.width)
        H -= H % 2
    ff = subprocess.Popen(["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24",
                           "-s", "%dx%d" % (W, H), "-r", str(FPS), "-i", "-",
                           "-c:v", "libx264", "-preset", "veryfast", "-crf", str(a.crf), "-tune", "stillimage",
                           "-pix_fmt", "yuv420p", "-movflags", "+faststart", out], stdin=subprocess.PIPE)
    total, carry, cache = 0, 0.0, {}

    def emit(img, seconds, marked=None):
        nonlocal total, carry
        carry += seconds * FPS
        count = int(carry)
        carry -= count
        ring_n = int(TOUCH_SECONDS * FPS)
        raw, raw_m = img.tobytes(), marked.tobytes() if marked is not None else None
        for k in range(count):
            ff.stdin.write(raw_m if (raw_m is not None and k < ring_n) else raw)
        total += count

    if a.edit and a.intro:
        emit(card(a.intro, a.intro_sub, kicker="GZreader"), 4.0)
    for s in segs:
        if s.kind == "card":
            num = next((i for i, c in enumerate(chapters) if c is s.chapter), 0) + 1
            emit(card(s.chapter["title"], s.chapter["sub"], number=num), s.dur)
        elif a.edit:
            img, marked = screen_frame(s, chapters, cache)
            emit(img, s.dur, marked)
        else:
            base = Image.open(os.path.join(s.folder, "f%05d.png" % s.n)).convert("RGB").resize((W, H), Image.LANCZOS)
            marked = None
            if s.touches:
                marked = base.copy()
                ring(marked, s.touches, W / Image.open(os.path.join(s.folder, "f%05d.png" % s.n)).width, 0, 0)
            emit(base, s.dur, marked)
    if a.edit and a.outro:
        emit(card(a.outro, a.outro_sub, kicker="GZreader"), 5.0)
    ff.stdin.close()
    if ff.wait() != 0:
        sys.exit("ffmpeg failed")
    print("%s: %.1f s (%d frames), %d chapters" % (out, total / FPS, total, len(chapters)))


if __name__ == "__main__":
    main()
