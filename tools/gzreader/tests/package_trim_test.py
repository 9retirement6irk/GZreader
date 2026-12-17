#!/usr/bin/env python3
"""The package leaves out ZenOS files GZreader never loads (package-common.sh's
GZ_UNUSED_ZENOS, removed by gz_trim). They stay in the repo as upstream has
them. This fails if a listed file is missing from the repo (an upstream merge
renamed it), isn't removed from a packaged tree, or if anything in the plugins
or the frontend starts to load one.

  python3 package_trim_test.py
"""
import os, re, subprocess, sys, tempfile

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
COMMON = os.path.join(REPO, "tools", "gzreader", "package-common.sh")
ZENOS = os.path.join(REPO, "plugins", "zenos.koplugin")
passed = failed = 0


def check(ok, what):
    global passed, failed
    if ok:
        passed += 1
        print("  ok   " + what)
    else:
        failed += 1
        print("  FAIL " + what)


out = subprocess.run(["bash", "-c", '. "$0"; echo "$GZ_UNUSED_ZENOS"', COMMON], capture_output=True, text=True)
unused = out.stdout.split()
check(len(unused) == 4, "four files are left out (%d)" % len(unused))
check(all(os.path.isfile(os.path.join(ZENOS, f)) for f in unused), "each is still in the repo, as upstream has it")

# nothing loads them: no require of the module path anywhere GZreader ships Lua
sources = []
for root in ("plugins", "frontend"):
    for d, _dirs, files in os.walk(os.path.join(REPO, root)):
        for name in files:
            if name.endswith(".lua"):
                sources.append(os.path.join(d, name))
loaded_by = {}
for f in unused:
    module = f[:-4]
    pat = re.compile(r"""["']%s["']""" % re.escape(module))
    for path in sources:
        if os.path.join(ZENOS, f) == path:
            continue
        with open(path, encoding="utf-8", errors="replace") as fh:
            if pat.search(fh.read()):
                loaded_by.setdefault(f, []).append(os.path.relpath(path, REPO))
check(not loaded_by, "nothing in the plugins or the frontend loads one of them %s" % (loaded_by or ""))

# gz_trim removes them from a packaged tree, and nothing beside them
with tempfile.TemporaryDirectory() as tmp:
    ko = os.path.join(tmp, "koreader")
    for f in unused + ["modules/settings/gz_updater.lua", "modules/global/patches/menu_font.lua"]:
        p = os.path.join(ko, "plugins", "zenos.koplugin", f)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        open(p, "w").close()
    os.makedirs(os.path.join(ko, "l10n"))
    os.makedirs(os.path.join(ko, "fonts", "noto"))
    font = "plugins/gzreader.koplugin/fonts/Mahjong.otf"
    os.makedirs(os.path.dirname(os.path.join(ko, font)))
    with open(os.path.join(REPO, font), "rb") as src, open(os.path.join(ko, font), "wb") as dst:
        dst.write(src.read())
    r = subprocess.run(["bash", "-c", 'set -e; . "$0"; gz_trim "$1"', COMMON, ko], capture_output=True, text=True)
    left = [f for f in unused if os.path.exists(os.path.join(ko, "plugins", "zenos.koplugin", f))]
    check(r.returncode == 0 and not left, "gz_trim takes them out of the package %s %s" % (left or "", r.stderr.strip()))
    check(os.path.getsize(os.path.join(ko, font)) > 0, "keep the Mahjong tile font")
    check(os.path.exists(os.path.join(ko, "plugins/zenos.koplugin/modules/settings/gz_updater.lua"))
          and os.path.exists(os.path.join(ko, "plugins/zenos.koplugin/modules/global/patches/menu_font.lua")),
          "…and leaves the files beside them")

# downloads of their own (the owner, 2026-12-04: smaller updates) and the Chinese keyboards
out = subprocess.run(["bash", "-c", '. "$0"; echo "$GZ_DOWNLOADED"; echo "$GZ_NO_KEYBOARDS"', COMMON], capture_output=True, text=True)
lines = out.stdout.splitlines()
downloaded, keyboards = lines[0].split(), lines[1].split()
check(len(downloaded) == 4 and len(keyboards) == 4 and all(os.path.isfile(os.path.join(REPO, f)) for f in downloaded + keyboards),
      "the game word lists, the colour emoji font and the Chinese keyboards are listed, and in the repo")
with tempfile.TemporaryDirectory() as tmp:
    ko = os.path.join(tmp, "koreader")
    keep = ["plugins/gzreader.koplugin/data/games/NOTICE.md", "plugins/gzreader.koplugin/fonts/OpenMoji-black-glyf.ttf",
            "frontend/ui/data/keyboardlayouts/en_keyboard.lua", "frontend/ui/data/keyboardlayouts/ja_keyboard.lua"]
    for f in downloaded + keyboards + keep:
        p = os.path.join(ko, f)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        open(p, "w").close()
    os.makedirs(os.path.join(ko, "l10n"))
    r = subprocess.run(["bash", "-c", 'set -e; . "$0"; gz_trim "$1"', COMMON, ko], capture_output=True, text=True)
    left = [f for f in downloaded + keyboards if os.path.exists(os.path.join(ko, f))]
    check(r.returncode == 0 and not left and all(os.path.exists(os.path.join(ko, f)) for f in keep),
          "gz_trim takes them out of every package, and leaves the black emoji font, the notice and the other keyboards %s" % (left or ""))
upd = open(os.path.join(REPO, "plugins", "gzreader.koplugin", "gzreader_update.lua")).read()
block = upd[upd.index("Update.NOT_PACKAGED = {"):upd.index("}", upd.index("Update.NOT_PACKAGED = {"))]
check(sorted(re.findall(r'\["([^"]+)"\] = true', block)) == sorted(downloaded + keyboards),
      "a source code zip update leaves out the same files (Update.NOT_PACKAGED)")
vk = open(os.path.join(REPO, "frontend", "ui", "widget", "virtualkeyboard.lua")).read()
zh = [f for f in keyboards if f.endswith("_keyboard.lua")]
check("VirtualKeyboard.dropMissingLayouts()" in vk and all(('= "%s"' % os.path.basename(f)[:-4]) in vk for f in zh),
      "the keyboard list drops a layout whose file isn't there (zh, zh_CN fall back to English)")
for f in zh:
    src = open(os.path.join(REPO, f)).read()
    check(any(os.path.basename(d) in src for d in keyboards if d.endswith("_data.lua")), "%s's data file is left out with it" % os.path.basename(f))
r = subprocess.run([sys.executable, "-I", os.path.join(REPO, "tools", "gzreader", "make_site_assets.py"), "--check"], capture_output=True, text=True)
check(r.returncode == 0, "GZreader's site has them, up to date (docs/games, docs/fonts: make_site_assets.py) %s" % r.stdout.strip())

print("package trim: %d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
