# Working on GZreader: for coding agents

GZreader is KOReader trimmed to reading, with ZenOS as its interface and GZreader's own plugin, for old Kindles, Kobos and Nooks. It connects to the owner's self-hosted services (books, notes, music, calendar, photos, home). People using it: [README](README.md) and the wiki (`wiki/`). People building it by hand: [DEVELOPING.md](DEVELOPING.md).

This file is for an AI agent (Claude Code, Gemini CLI or another) asked to change GZreader. Read it before starting. The longer references are in [`agents/`](agents/): open the one your task needs.

| Page | Read it when |
|---|---|
| [agents/gzreader-now.md](agents/gzreader-now.md) | you need to say how GZreader works: devices and packages, folders on the device, Settings' rows, tabs |
| [agents/setup.md](agents/setup.md) | setting up a machine to run the tests and the emulator |
| [agents/code-map.md](agents/code-map.md) | finding the file for a feature (a history of the code by PR; long) |
| [agents/working-together.md](agents/working-together.md) | opening a PR, the `beta` label and test builds, merging several PRs |
| [agents/lessons.md](agents/lessons.md) | before writing code: traps earlier PRs fell into, and known issues |
| [agents/device-facts.md](agents/device-facts.md) | anything hardware: the DX, the Nook, e-ink, jailbreaks, logs, Grimmory's API |
| [agents/upstream-merges.md](agents/upstream-merges.md) | merging a new ZenOS or KOReader, or touching a ZenOS file |

**Before stating how GZreader works, check it.** The wiki is the user documentation and is kept current with every PR; the code on `main` is the final word. These pages describe things as they were when written.

## How work is done

- Only the owner's main session merges into `main` and assigns version numbers. Work on your own branch (`fix/…`, `feat/…`, `docs/…`, `ci/…`) and open a PR to `main`. Before starting, look at the open PRs for overlapping work.
- Merge only when the owner asks for it ("merge 36"). Otherwise open the PR, say it's ready, and wait.
- Run the full suite before pushing (`bash tools/gzreader/tests/run.sh <tree>`; see [setup](agents/setup.md)) and add tests for every behaviour change. CI ("GZreader tests") must be green. Never push red.
- A change that reaches devices needs a changelog line at the top of `plugins/gzreader.koplugin/gzreader_changelog.lua` under `version = "next"`. Don't edit `GZREADER_VERSION`.
- A user-facing change also goes in the matching page of `wiki/` (published to the GitHub wiki on merge; don't edit the wiki on GitHub).
- In the PR, say what changed for the user, what you tested, and what the owner should try on a device: exact steps, and which logs to send back (`gzreader.log`, `crash.log`).
- When the PR's tests pass, add the label `beta` so it goes into the next test build, then check the combine took it ([working together](agents/working-together.md)).
- Never create releases, change repository settings, push to `main`, `beta` or `updates`, or delete branches: the owner does those.

What's open and what's merged is on GitHub (the PR list, `git log`). This repository keeps no status page.

## Rules for every change

- **Tests**: add/adjust tests with every behaviour change; run the full suite before pushing. Never push red.
- **One change per PR**: the owner tests PRs on devices one at a time (2026-11-08), so a PR carries one change he can try and judge on its own (#39 and #45 were split into #39 + #69, #71, #72, #45, #70, #73 for this).
- **Version and changelog**: see "Working with several agents" — on a branch, the changelog entry goes under `version = "next"`; only the merging agent sets numbers. Docs-only or CI-only changes need no entry. Write each line as `{ short = "a few words for the What's new screen", text = "the full explanation" }` on **one line** (beta combines "next" lines line by line); `short` ≤ 120 characters. A test fails if a "next" line has no `short` (beta's tests failed on a plain-string line).
- **Commit messages**: a short first line (under ~70 characters), details in the body. GitHub cuts long first lines with "…", and a release without notes shows the tagged commit's message (1.22.6, 1.26.6 and 1.26.7 looked cut off).
- **Sync page cache-busting**: if `docs/sync/gzsync.js` changes, update `?v=<first 10 hex of sha256(gzsync.js)>` in `docs/sync/index.html` (a test checks it).
- **`keeps.py`** fails after an intended upstream change: `python3 tools/gzreader/tests/keeps.py --update` (or add just the changed file's line, to keep other branches' counts out of your diff: on main `--update` also rewrites ~25 other files' counts, so prefer adding the line by hand). A new GZreader change in a ZenOS/KOReader file: add that file's line (its mark count) too.
- **JSON on the device**: use `require("gzreader_json")` (rapidjson, LuaJSON fallback; since 1.27.0 every module); a list that must be `[]` when empty needs `Json.list()` or both marks (`__jsontype = "array"` too: rapidjson ignores `__is_luajson_array`). `json_test.lua` fails on a direct `require("json")` and checks both marks. The sync page tolerates `{}` for a list (`asList`).
- **Docs**: user-facing changes go in the matching `wiki/` page (README/landing page for headline features); there is no GZREADER.md any more. Menu paths: the quick panel and Settings' nine rows as they are now ("GZreader now" above, the wiki's Settings page), never the old Home/Reading/Grimmory menus or the pre-1.32 Settings paths (General → Advanced, Downloads, Connections, Interface). Several open PRs add bullets to `wiki/Performance.md`: put yours next to a bullet nobody else's PR is next to (two PRs inserting at the same place, or both at the end of the file, keep each other out of `beta`). The same goes for any wiki page: a new line right before or after a line another open PR changes is a clash too (#48's bullet just under #44's edited Settings line kept #48 out of `beta`; #75's bullet after Covers clashed with #59's line there and #76's test block with #60's: both were left out of `beta` and settled by hand at the 1.27.0 merge); leave at least one untouched line in between, and check with a trial merge into `origin/beta`.
- **No migration steps by default** (the owner, 2026-11-20: "so far I'm the only user of GZreader"). Don't add code that converts, moves, renames or clears what an older build left (old setting names, old file places, old formats, "once only" flags, fallbacks that still read an old name), and don't keep compatibility shims for old callers. Change the thing and move on. If a change really would lose the owner's data on his own devices, say so in the PR and ask before adding a step. When removing a feature or renaming something, just remove or rename it.
- **Colour (colour e-ink screens)**: the owner uses a Kindle Scribe Colorsoft (2026-11-20). Anything that draws something with a natural colour — a picture, an icon, a sticker, a tag, a calendar, a mood, a highlight, a chart — should show that colour where the screen can, and stay exactly as before on grey screens. Check `require("gzreader_colour").enabled()` (a colour screen with KOReader's colour rendering on; `Colour.variant(path)` for a picture's `colour/` version), paint with `Blitbuffer.ColorRGB32(r, g, b, 0xFF)` through the RGB painters (`paintRectRGB32`, `paintRoundedRectRGB32`; plain `paintRect` turns a colour grey; `setPixel`/`paintCircle` keep it), draw on a `TYPE_BBRGB32` canvas (a `TYPE_BB8` one throws the colour away) and don't grey a picture GZreader makes or downloads (KOReader's `RenderImage` already decodes in colour there). Pages that make pictures for the Kindle (the sync page, the setup page) ask `outbox.kindle.colour` / the setup state's `colour`. Test both ways (stub `Colour.enabled`), and say in the PR what a colour Kindle shows. The colour PRs #321–#330 and `claude/colour-prs-status.md` show the patterns.
- **Moving a PR onto a new base**: rebuild its own diff on the new base and force-push, after asking the owner (the permission check blocks a force-push otherwise). Don't use a merge commit on the old head: in a trial beta those clashed in `credocument.lua`, `gzlowmem.lua` and `gzreader_async.lua`, because the old base's history reads as deletions. (Merging *main* into a PR branch to update it is fine: an ordinary push.)
- **Releases**: only the owner tags/publishes releases. Agents don't create releases or change repo settings.
- **Merging**: the merging agent merges only when the owner asks for it (e.g. "merge 36") — also in the project instructions; an automatic check blocks merging without an explicit request: open the PR, say it's ready, and wait.
- **Commit footer**: `Co-Authored-By: Claude <noreply@anthropic.com>` plus the session link.
- **Performance**: a change that should cost more CPU on purpose records a new baseline (`perf_check.py --update`, #39). The performance review (Claude Docs "GZreader performance review", 2026-11-08) lists the measured hot spots and a 20-item plan: items 1–6 are #39 (CI budgets) + #69, #71, #72, #45, #70, #73; then 7 #52, 8 #54, 9 #55, 10 #56, 11 #58, 12 #57, 13 #59, 14 #60, 15 #61, 16 #62, 17 #63, 18 #66, 19 #64, 20 #65; plus #82 (pause while opening). In 1.27.0: #39 #45 #52 #58 #59 #60 #65 #66 #69 #70 #72 #73 #82; in 1.28.0: #54; open: #55 #57 #61 #62 #63 #64 (#56 and #71 closed). Work done only to write a log line is skipped while diagnostic logging is off (#41).

## Security and privacy (never break these)

- Never store or log passwords or tokens (Grimmory, Memos, CalDAV, Plex, Cloudflare Access). Calendar links (webcal/ICS with keys) never in logs: only the host. Setup tokens and PINs never logged.
- The only stored credentials: `.gzsync/keys.json` on the Kindle, AES-256-GCM under a PBKDF2 (600k) key from the user's PIN, written by the sync page only; the Grimmory password is never kept (refresh token only).
- No real personal domains, emails or SSIDs in fixtures, previews or screenshots: use `example.com`. No Sony branding in mockups. Magic-shelf rules never shown. Logs carry no SSIDs or Wi‑Fi passwords; don't read the Nook's `wpa_supplicant.conf`.
- The developer's own endpoints (the debug-report feeds in `gzreader_remote.lua` and the sync page's fallback in `gzsync.js`) are in the code on the owner's request; tests and fixtures still use example.com. Debug reports carry log lines, which can name books and files, and Send to the developer carries what the user typed: the user-facing texts say so (the Kindle's box, the sync page's Diagnostics box, the page's footer); keep them accurate when changing what's sent. Don't ask the owner for `settings.reader.lua` to debug: ask for gzreader.log/crash.log and what was done.
- Don't run downloaded third-party binaries outside the emulator/CI's documented use.

## Keeping these pages true

- They're changed through PRs like the code. A PR that makes a line here wrong fixes the line.
- A lesson that outlives its PR goes in [agents/lessons.md](agents/lessons.md), in that PR.
- Keep out of these pages: anything private to the owner (addresses, accounts, findings from security reviews) and anything that changes daily (which PRs are open).
