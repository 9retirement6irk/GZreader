#!/usr/bin/env python3
"""Memos' drawing engine (@usememos/canvas) in a browser, for GZreader's drawing tests.

GZreader reads and writes Memos' drawings (gzreader_drawing.lua). What Memos'
own sheet makes of a drawing is decided by the engine in its web app, so the
samples the tests read are made with it, and what GZreader writes is checked
by opening it in it.

  python3 -I tools/gzreader/tests/memos_engine.py samples <out dir>
      Makes memos-v2.canvas.png with the engine that writes scene format
      version 2 (26.12.1) and memos-v3.canvas.png with the one that writes
      version 3 (26.12.3): shapes with words, a sticky note, arrows with
      words, a curved arrow, heads at both ends, pen strokes with and without
      pressure, a highlighter stroke, strokes its part eraser cut, ruled
      paper, and in version 2 a step marker. The shapes are added the way a
      program adds them (applyChanges), the strokes are drawn and erased with
      pen events. And memos-newer.canvas.png: a small drawing made with the
      newest engine and then stored as the version after the newest one it
      writes (4), which no engine and no GZreader reads: to see what each
      does with a drawing from a later Memos. The tests' copies are in
      tools/gzreader/tests/media/.

  python3 -I tools/gzreader/tests/memos_engine.py check <dir> [<dir> ...]
      Opens every *.canvas.png of each <dir> in the engine Memos has today
      (26.11.3: reads version 1) and in the next (26.12.3: versions 1 to 3),
      as the sheet does: reads the scene from the PNG, opens it, exports it.
      Prints what each engine made of each drawing. Fails when an engine
      doesn't open a drawing whose version it reads. drawing_test.lua leaves
      what GZreader wrote in its output folder (its fourth argument).

  python3 -I tools/gzreader/tests/memos_engine.py same <rewritten.png> <original.png>
      Opens both in the newest engine and compares them as it holds them:
      every element of the original must be in the rewritten one, the same
      in every field (GZreader writes back what it read; a null it read as
      nothing must come to the same thing in the engine). Fails when one
      differs. For drawing_test.lua's drawing-20261221-100002 and -100003
      against media/memos-v2 and -v3.canvas.png.

Options: --packs <dir> takes the engines from usememos-canvas-<version>.tgz
files there (as `npm pack` names them) instead of fetching them.

Needs npm (the engines come from the npm registry) and Playwright with
Chromium. Not part of run.sh, which needs no network.
"""
import argparse
import base64
import functools
import http.server
import json
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import threading

READS = {"26.11.3": 1, "26.12.1": 2, "26.12.3": 3}  # engine: the newest scene version it opens
SAMPLES = (("26.12.1", "memos-v2.canvas.png"), ("26.12.3", "memos-v3.canvas.png"))
CHECKED = ("26.11.3", "26.12.3")
NEWER = ("26.12.3", "memos-newer.canvas.png", 4)  # made with this engine, stored as this version

PAGE = """<!doctype html><meta charset="utf-8"><title>memos engine</title>
<style>html,body{margin:0;background:#fff}#host{width:1200px;height:900px}</style>
<div id="host"></div>
<script type="module">
const v = new URLSearchParams(location.search).get('v');
try { window.engine = await import(`/${v}/package/dist/index.js`); } catch (e) { window.failed = String(e); }
window.ready = true;
</script>
"""

# Draws the sample in the page. Returns { png (base64), scene, notes }.
MAKE = r"""
async ({ version }) => {
  const E = window.engine, host = document.getElementById('host');
  const notes = [];
  // (Memos' own paper and ink: what its drawings have, and gzreader_drawing.lua's PAPER and INK)
  const h = E.createCanvas(host, { tools: 'full', theme: { paper: '#fbfaf7', text: '#1a1a1a' } });
  const root = host.querySelector('.memos-canvas');
  const tick = () => new Promise((r) => requestAnimationFrame(() => r()));

  // shapes with words, a sticky note, lines with words: as a program adds them
  const changes = [
    { add: { type: 'rectangle', id: 'box', x: 40, y: 40, text: 'Order service' } },
    { add: { type: 'diamond', id: 'paid', x: 360, y: 20, text: 'Paid in full?', fill: '#d3f9d8' } },
    { add: { type: 'ellipse', id: 'done', x: 700, y: 40, text: 'Done', color: '#1971c2' } },
    { add: { type: 'arrow', id: 'charge', from: 'box', to: 'paid', text: 'charge' } },
    { add: { type: 'line', id: 'yes', from: 'paid', to: 'done', text: 'yes', color: '#c92a2a' } },
    { add: { type: 'note', id: 'retry', x: 40, y: 220, text: 'Retry three times, then tell the customer' } },
    { add: { type: 'text', id: 'words', x: 320, y: 250, text: 'Words on the paper' } },
    { add: { type: 'arrow', id: 'bend', points: [[320, 420], [480, 500], [640, 420]] } },
    { add: { type: 'line', id: 'both', points: [[700, 260], [900, 330]] } },
    { add: { type: 'rectangle', id: 'plain', x: 700, y: 400, width: 160, height: 90, fill: '#ffd8a8' } },
  ];
  const applied = h.applyChanges(changes);
  if (!applied.applied) return { error: 'applyChanges: ' + JSON.stringify(applied.errors) };
  h.setPaperPattern('ruled', 32);
  await tick();

  // pen strokes, drawn with pointer events at scene coordinates
  const at = (x, y) => { const v = h.getViewport(), r = root.getBoundingClientRect(); return [r.left + (x + v.scrollX) * v.zoom, r.top + (y + v.scrollY) * v.zoom]; };
  let pointer = 10;
  const draw = (pts, type, pressure) => {
    const id = pointer++;
    const ev = (name, i, buttons) => {
      const [cx, cy] = at(pts[i][0], pts[i][1]);
      root.dispatchEvent(new PointerEvent(name, { pointerId: id, pointerType: type, isPrimary: true, bubbles: true, cancelable: true,
        clientX: cx, clientY: cy, pressure: name === 'pointerup' ? 0 : pressure(i), button: name === 'pointermove' ? -1 : 0, buttons }));
    };
    ev('pointerdown', 0, 1);
    for (let i = 1; i < pts.length; i++) ev('pointermove', i, 1);
    ev('pointerup', pts.length - 1, 0);
  };
  const wave = (x0, y0, n, dx, amp) => Array.from({ length: n }, (_, i) => [x0 + i * dx, y0 + amp * Math.sin(i / 3)]);
  h.zoomTo(1);
  await tick();
  h.setTool('pen');
  draw(wave(60, 480, 40, 5, 14), 'mouse', () => 0.5);                                // a mouse: pressure simulated
  draw(wave(60, 540, 40, 5, 10), 'pen', (i) => 0.2 + 0.6 * Math.abs(Math.sin(i / 6))); // a pen: its own pressure
  h.setStyle({ strokeWidth: 4 });
  draw(wave(60, 600, 30, 7, 6), 'mouse', () => 0.5);                                 // a thick one, to be cut
  h.setStyle({ strokeWidth: 2 });
  h.setTool('highlighter');
  draw([[310, 262], [380, 264], [450, 261], [520, 263]], 'mouse', () => 0.5);        // over the words
  draw(wave(320, 600, 30, 7, 4), 'mouse', () => 0.5);                                // one more, to be cut
  await tick();
  // the part eraser, down through the thick stroke and the second highlight
  if (typeof h.setToolOptions === 'function') {
    h.setToolOptions({ eraser: 'part' });
    h.setTool('eraser');
    draw([[160, 570], [160, 590], [160, 610], [160, 630]], 'mouse', () => 0.5);
    draw([[420, 570], [420, 590], [420, 610], [420, 630]], 'mouse', () => 0.5);
  } else notes.push('no part eraser in this engine');
  if (h.getToolOptions?.().eraser === 'part') h.setToolOptions({ eraser: 'element' });
  // a step marker (the engines that had the tool)
  if (E.ALL_TOOLS.includes('step')) {
    h.setTool('step');
    draw([[940, 80]], 'mouse', () => 0.5);
    h.commitText?.();
  }
  h.setTool('select');
  h.commitText?.();
  await tick();

  // what the sheet has no button for yet, but the format has: put in the scene and opened again
  const scene = JSON.parse(JSON.stringify(h.getScene()));
  for (const el of scene.elements) {
    if (el.id === 'bend') el.curved = true;
    if (el.id === 'both') { el.startArrowhead = 'arrow'; el.endArrowhead = 'arrow'; }
  }
  h.setScene(scene);
  await tick();
  const blob = await h.exportPng();
  const bytes = new Uint8Array(await blob.arrayBuffer());
  let bin = '';
  for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  const read = await E.readScenePng(blob);
  return { png: btoa(bin), scene: read.scene ?? null, reason: read.reason ?? null, notes };
}
"""

# Draws the small drawing that's then stored as a later version. Returns { png (base64), scene }.
MAKE_NEWER = r"""
async () => {
  const E = window.engine, host = document.getElementById('host');
  const h = E.createCanvas(host, { tools: 'full', theme: { paper: '#fbfaf7', text: '#1a1a1a' } });
  const applied = h.applyChanges([
    { add: { type: 'note', id: 'why', x: 40, y: 40, text: 'Stored as a later version of the format than this GZreader reads' } },
    { add: { type: 'rectangle', id: 'what', x: 340, y: 70, text: 'Shown as its picture' } },
    { add: { type: 'arrow', id: 'so', from: 'why', to: 'what' } },
  ]);
  if (!applied.applied) return { error: 'applyChanges: ' + JSON.stringify(applied.errors) };
  h.setTool('select');
  await new Promise((r) => requestAnimationFrame(() => r()));
  const blob = await h.exportPng();
  const bytes = new Uint8Array(await blob.arrayBuffer());
  let bin = '';
  for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  const read = await E.readScenePng(blob);
  return { png: btoa(bin), scene: read.scene ?? null, reason: read.reason ?? null };
}
"""

# Opens one drawing in the page's engine. Returns what it made of it.
OPEN = r"""
async ({ png }) => {
  const E = window.engine, host = document.getElementById('host');
  const bytes = Uint8Array.from(atob(png), (c) => c.charCodeAt(0));
  const blob = new Blob([bytes], { type: 'image/png' });
  const read = await E.readScenePng(blob);
  if (!read.scene) return { opened: false, reason: read.reason ?? 'no scene' };
  host.replaceChildren();
  let error = null;
  const h = E.createCanvas(host, { onError: (e) => { error = String(e && (e.message || e.code || e)); } });
  try {
    h.setScene(read.scene);
    await new Promise((r) => requestAnimationFrame(() => r()));
    const out = await h.exportPng();
    const again = await E.readScenePng(out);
    const kinds = {};
    for (const el of h.getScene().elements) kinds[el.type] = (kinds[el.type] ?? 0) + 1;
    return { opened: true, held: h.getScene().version, elements: h.getScene().elements.length, kinds,
      written: again.scene ? again.scene.version : null, bytes: out.size, error, scene: h.getScene() };
  } catch (e) {
    return { opened: false, reason: 'threw: ' + String(e) };
  } finally {
    h.destroy();
  }
}
"""


def fetch_engines(versions, root, packs):
    """Each engine's package unpacked under root/<version>/package."""
    for v in versions:
        name = f"usememos-canvas-{v}.tgz"
        if packs:
            tgz = os.path.join(packs, name)
            if not os.path.isfile(tgz):
                sys.exit(f"no {name} in {packs}")
        else:
            got = os.path.join(root, "packs")
            os.makedirs(got, exist_ok=True)
            subprocess.run(["npm", "pack", "--silent", f"@usememos/canvas@{v}", "--pack-destination", got], check=True,
                           stdout=subprocess.DEVNULL)
            tgz = os.path.join(got, name)
        dest = os.path.join(root, v)
        os.makedirs(dest)
        with tarfile.open(tgz) as tar:
            # (only the package's own plain files: nothing absolute, nothing that climbs out, no links)
            for m in tar.getmembers():
                parts = m.name.split("/")
                if not m.isfile() or parts[0] != "package" or ".." in parts or m.name.startswith("/"):
                    continue
                target = os.path.join(dest, *parts)
                os.makedirs(os.path.dirname(target), exist_ok=True)
                with tar.extractfile(m) as src, open(target, "wb") as out:
                    shutil.copyfileobj(src, out)


class Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


def serve(root):
    with open(os.path.join(root, "page.html"), "w", encoding="utf-8") as f:
        f.write(PAGE)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Quiet, directory=root))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def with_engines(versions, packs, work):
    from playwright.sync_api import sync_playwright

    root = tempfile.mkdtemp(prefix="memos-engine-")
    server = None
    try:
        fetch_engines(versions, root, packs)
        server = serve(root)
        port = server.server_address[1]
        with sync_playwright() as p:
            browser = p.chromium.launch()
            try:
                def page_for(v):
                    page = browser.new_page(viewport={"width": 1200, "height": 900})
                    page.goto(f"http://127.0.0.1:{port}/page.html?v={v}")
                    page.wait_for_function("window.ready === true")
                    failed = page.evaluate("window.failed || null")
                    if failed:
                        sys.exit(f"engine {v} didn't load: {failed}")
                    return page
                return work(page_for)
            finally:
                browser.close()
    finally:
        if server:
            server.shutdown()
        shutil.rmtree(root, ignore_errors=True)


def samples(out_dir, packs):
    os.makedirs(out_dir, exist_ok=True)

    def work(page_for):
        bad = 0
        for v, name in SAMPLES:
            page = page_for(v)
            res = page.evaluate(MAKE, {"version": v})
            page.close()
            if res.get("error") or not res.get("scene"):
                print(f"FAIL {name}: engine {v}: {res.get('error') or res.get('reason')}")
                bad += 1
                continue
            scene = res["scene"]
            with open(os.path.join(out_dir, name), "wb") as f:
                f.write(base64.b64decode(res["png"]))
            kinds = {}
            for el in scene["elements"]:
                kinds[el["type"]] = kinds.get(el["type"], 0) + 1
            marks = sorted({k for el in scene["elements"] for k in ("highlight", "asDrawn", "curved", "step") if el.get(k) is True}
                           | {k for el in scene["elements"] for k in ("label", "note", "startArrowhead") if el.get(k)})
            print(f"{name}: engine {v}, scene version {scene['version']}, {len(scene['elements'])} elements "
                  f"({', '.join(f'{n} {k}' for k, n in sorted(kinds.items()))}); with {', '.join(marks)}; "
                  f"paper {scene['appState'].get('paperPattern')} {scene['appState'].get('paperSpacing')}"
                  + (f"; {'; '.join(res['notes'])}" if res.get("notes") else ""))
            if scene["version"] != READS[v]:
                print(f"FAIL {name}: expected scene version {READS[v]}")
                bad += 1
        # one more, stored as a version nothing reads yet
        v, name, version = NEWER
        page = page_for(v)
        res = page.evaluate(MAKE_NEWER)
        page.close()
        png = None if res.get("error") or not res.get("scene") else with_version(base64.b64decode(res["png"]), version)
        if not png:
            print(f"FAIL {name}: engine {v}: {res.get('error') or res.get('reason') or 'no scene in its picture'}")
            return bad + 1
        path = os.path.join(out_dir, name)
        with open(path, "wb") as f:
            f.write(png)
        print(f"{name}: engine {v}, {len(res['scene']['elements'])} elements, stored as scene version {stored_version(path)}")
        if stored_version(path) != version:
            print(f"FAIL {name}: expected scene version {version}")
            bad += 1
        return bad

    return with_engines(sorted({v for v, _n in SAMPLES} | {NEWER[0]}), packs, work)


def check(dirs, packs):
    files = []
    for d in dirs:
        files += sorted(os.path.join(d, n) for n in os.listdir(d) if n.endswith(".canvas.png"))
    if not files:
        sys.exit("no *.canvas.png there")

    def work(page_for):
        bad = 0
        for v in CHECKED:
            page = page_for(v)
            for path in files:
                with open(path, "rb") as f:
                    png = base64.b64encode(f.read()).decode("ascii")
                res = page.evaluate(OPEN, {"png": png})
                name = os.path.basename(path)
                if res["opened"]:
                    kinds = ", ".join(f"{n} {k}" for k, n in sorted(res["kinds"].items()))
                    line = (f"engine {v}  opened  {name}: stored as version {stored_version(path)}, {res['elements']} elements ({kinds}), "
                            f"exported as version {res['written']}")
                    if res.get("error"):
                        line += f"; reported: {res['error']}"
                        bad += 1
                        line = "FAIL " + line
                    print(line)
                else:
                    # (a version the engine doesn't read is refused, and that's right: only said)
                    stored = stored_version(path)
                    expected = stored is not None and stored > READS[v]
                    print(f"{'' if expected else 'FAIL '}engine {v}  refused {name}: {res['reason']}"
                          + (f" (stored as version {stored}: as it should)" if expected else ""))
                    if not expected:
                        bad += 1
            page.close()
        print(f"memos engines: {len(files)} drawings in {len(CHECKED)} engines, {bad} not as they should be")
        return bad

    return with_engines(list(CHECKED), packs, work)


def same(rewritten, original, packs):
    newest = CHECKED[-1]

    def work(page_for):
        page = page_for(newest)
        held = []
        for path in (rewritten, original):
            with open(path, "rb") as f:
                res = page.evaluate(OPEN, {"png": base64.b64encode(f.read()).decode("ascii")})
            if not res["opened"]:
                print(f"FAIL engine {newest} didn't open {os.path.basename(path)}: {res['reason']}")
                return 1
            held.append(res["scene"])
        page.close()
        now = {el["id"]: el for el in held[0]["elements"]}
        differ = [el["id"] for el in held[1]["elements"] if now.get(el["id"]) != el]
        order = [el["id"] for el in held[0]["elements"] if el["id"] in {e["id"] for e in held[1]["elements"]}] == [el["id"] for el in held[1]["elements"]]
        state = {k: v for k, v in held[0]["appState"].items() if k not in ("scrollX", "scrollY", "zoom")} == \
                {k: v for k, v in held[1]["appState"].items() if k not in ("scrollX", "scrollY", "zoom")}
        print(f"engine {newest}: {os.path.basename(rewritten)} against {os.path.basename(original)}: {len(held[1]['elements'])} elements of the original, "
              f"{len(differ)} differ{' (' + ', '.join(differ) + ')' if differ else ''}; their order {'kept' if order else 'CHANGED'}; "
              f"paper and the rest of appState {'the same' if state else 'DIFFERENT'}; {len(held[0]['elements']) - len(held[1]['elements'])} added")
        return 0 if not differ and order and state else 1

    return with_engines([newest], packs, work)


def stored_version(path):
    """The scene's version as stored in the PNG, read without the engine (None when it can't be)."""
    import struct
    import zlib

    with open(path, "rb") as f:
        data = f.read()
    pos = 8
    while pos + 8 <= len(data):
        length, ctype = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        if ctype == b"IDAT":
            break
        try:
            if ctype == b"zTXt" and body.startswith(b"memos-canvas\0\0"):
                return json.loads(zlib.decompress(body[14:])).get("version")
            if ctype == b"tEXt" and body.startswith(b"memos-canvas\0"):
                return json.loads(body[13:].decode("latin-1")).get("version")
        except (ValueError, zlib.error):
            return None
        pos += 12 + length
    return None


def with_version(data, version):
    """PNG bytes `data` with the scene in them stored as `version` (None when there's no scene to change)."""
    import struct
    import zlib

    out, pos, changed = [data[:8]], 8, False
    while pos + 8 <= len(data):
        length, ctype = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        packed = ctype == b"zTXt" and body.startswith(b"memos-canvas\0\0")
        plain = ctype == b"tEXt" and body.startswith(b"memos-canvas\0")
        if (packed or plain) and not changed:
            scene = json.loads(zlib.decompress(body[14:]) if packed else body[13:].decode("latin-1"))
            scene["version"] = version
            text = json.dumps(scene, separators=(",", ":")).encode("ascii")
            body = b"memos-canvas\0\0" + zlib.compress(text) if packed else b"memos-canvas\0" + text
            out.append(struct.pack(">I", len(body)) + ctype + body + struct.pack(">I", zlib.crc32(ctype + body) & 0xFFFFFFFF))
            changed = True
        else:
            out.append(data[pos:pos + 12 + length])
        pos += 12 + length
    return b"".join(out) if changed else None


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--packs", help="a folder with usememos-canvas-<version>.tgz files (instead of npm pack)")
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("samples")
    s.add_argument("out")
    c = sub.add_parser("check")
    c.add_argument("dirs", nargs="+")
    m = sub.add_parser("same")
    m.add_argument("rewritten")
    m.add_argument("original")
    args = ap.parse_args()
    if args.cmd == "samples":
        bad = samples(args.out, args.packs)
    elif args.cmd == "check":
        bad = check(args.dirs, args.packs)
    else:
        bad = same(args.rewritten, args.original, args.packs)
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
