For developers. More in [DEVELOPING.md](https://github.com/9retirement6irk/GZreader/blob/main/DEVELOPING.md) in the repository.

## Rebuild the package

```sh
tools/gzreader/package-kindle.sh koreader-kindle-legacy-v2026.07.1.zip out/   # Kindle 2, DX, 3
tools/gzreader/package-kindle.sh koreader-kindle-v2026.07.1.zip out/          # Kindle 4, Kindle Touch
tools/gzreader/package-kindle.sh koreader-kindlehf-v2026.07.1.zip out/        # touch, firmware 5.16.3+
tools/gzreader/package-kindle.sh koreader-kindlepw2-v2026.07.1.zip out/       # touch, firmware 5.6.1–5.16.2
tools/gzreader/package-kobo.sh koreader-kobo-v2026.07.1.zip out/              # Kobos (.adds/koreader, NickelMenu, KFMon)
```

The steps both scripts share (the overlay, trimming, bytecode) are
in `tools/gzreader/package-common.sh`. The update package comes from
`package-kindle.sh` and is the same for every device: it carries the Kobo's
start script as `koreader/kobo-koreader.sh` (a Kobo installs it as its
`koreader.sh`) and keeps KOReader's Kobo device code.

The branch changes only Lua and shell scripts, so the script overlays it onto
the official release built from the same tag rather than rebuilding the
native toolchain.

It then precompiles the Lua code to LuaJIT bytecode with the release's own `luajit` (through `qemu-arm-static`), so loading is quicker. Without qemu it warns and ships source; `GZ_BYTECODE=0` turns it off.

## Publishing a release

Publishing an update is just making a GitHub release:

1. Set `GZREADER_VERSION` to the day's version and add an entry to
   `plugins/gzreader.koplugin/gzreader_changelog.lua` with that version, push.
   Releases are named for the day they're made, as **year.month.day** with
   two-digit months and days: `2026.11.21`. A second release on the same day
   adds `.2` (`2026.11.21.2`), a third `.3`.
   `tools/gzreader/next-version.py` prints the right one (the day in New
   York, counting the tags already made); `--write` puts it in
   `GZREADER_VERSION`. Each changelog line is
   `{ short = "…", text = "…" }`: `short` for the What's new screen (a few
   words), `text` for the changelog and the release notes.
2. On GitHub: Releases → Draft a new release → tag `v<version>` (for
   example `v2026.11.21`) → Publish.

Versions up to 1.35.0 were numbered (`1.35.0`); the first one named by date
comes after them, since every version is compared number by number
(2026 > 1). Test builds are `<version>-beta.<commit>` as before, for
example `2026.11.21-beta.d6819bd`, and come before that day's release.

The "GZreader release packages" workflow then builds and attaches the full
installs (`gzreader-kindle-legacy-<version>.zip`,
`gzreader-kindle-<version>.zip`, `gzreader-kindlehf-<version>.zip`, `gzreader-kindlepw2-<version>.zip`,
`gzreader-kobo-<version>.zip`) and
`gzreader-update.zip` (what every Kindle downloads, ~6 MB: Lua only, the same
for all of them). If a release has no
attached files, Kindles use the release's source code zip instead (~9 MB),
taking only `frontend/`, `reader.lua`, `koreader.sh` and the installed
plugins from it.

## What the packages leave out

To keep updates small, some files are left out of every package (`tools/gzreader/package-common.sh`) and downloaded by the device when it needs them:

- The sticker, paper, ornament and wallpaper packs, and the English dictionary: from GZreader's website (`docs/stickers`, `docs/papers`, `docs/ornaments`, `docs/wallpapers`, `docs/dictionary`).
- The games' word lists (`plugins/gzreader.koplugin/data/games/*.txt`, 0.6 MB zipped) and the colour emoji font (1.5 MB, colour screens only): from `docs/games` and `docs/fonts` (`GZ_DOWNLOADED`; `gzreader_assets.lua`). They stay in the repository. After changing one, run `python3 tools/gzreader/make_site_assets.py` to rebuild the website's copy; `package_trim_test.py` fails until you do.
- KOReader's Chinese keyboards (1.6 MB of data, `GZ_NO_KEYBOARDS`): the keyboard list leaves out a layout whose file isn't there.

A test build reads `docs/` from the `beta` branch, as it does the packs.

## The dictionary

The English dictionary isn't in the packages. `tools/gzreader/make-dictionary.sh out.zip` builds `gzreader-dictionary.zip` from Open English WordNet (needs `dictzip`); the same version always gives the same bytes. It's in two places. `docs/dictionary/` holds the zip and its `index.json` (version, size, SHA-256) on GZreader's website, beside the packs: Kindles, hubs and the sync page fetch it from there first. `tools/gzreader/publish-dictionary.sh --site` rebuilds that copy, and `dictionary_site_test.py` fails until you do after changing the converter or WordNet's edition. `tools/gzreader/publish-dictionary.sh` puts it on the `updates` branch with `dictionary.json` too, only when that version isn't there yet; that copy is the fallback. The release and test-build workflows both run it, and each release also has the zip attached.
