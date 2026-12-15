# gzencode

GZreader's MP3 encoder, for voice notes. A Kindle with a microphone records
plain 16-bit sound (16 kHz, one channel: 1.9 MB a minute as a WAV) and has no
encoder of its own (its GStreamer has no encoders at all; checked on a Scribe
Colorsoft). `gzencode` makes the recording an MP3 at 32 kbit/s (0.24 MB a
minute) before it goes to Memos, so it uploads and transcribes sooner and
plays in any browser or player.

    gzencode <rate> <channels> <kbps> < sound.s16le > sound.mp3

Raw signed 16-bit little-endian sound on stdin (channels interleaved), an MP3
of constant bit rate on stdout. Exit 0: all written; 2: a rate and bit rate
MP3 doesn't have together, or a wrong command line; 1: reading or writing
failed. `gzreader_recorder.lua` (`Recorder.toMp3`) runs it as

    tail -c +45 note.wav | gzencode 16000 1 32 > note.mp3

and keeps the WAV when it fails or what it wrote isn't an MP3 of about the
right size.

The built program is `plugins/gzreader.koplugin/bin/gzencode-armhf` (static,
musl, ARMv7 hard float, ~290 KB). It ships in every Kindle package and
update; only Kindles that record run it. Nothing is installed anywhere else
on the Kindle.

## Sources and licences

- `gzencode.c`: GZreader (AGPL-3.0).
- `shine/`: [Shine](https://github.com/toots/shine) at 1fbbe00 (its
  `src/lib`, unchanged), a fixed-point MP3 encoder, LGPL-2.0-or-later
  (`shine/COPYING`).

## Rebuilding

    pip install ziglang            # Zig 0.17 used for the committed build
    CPU=cortex_a7 tools/gzreader/gzencode/build.sh arm-linux-musleabihf plugins/gzreader.koplugin/bin/gzencode-armhf

For testing on a PC: `build.sh x86_64-linux-musl /tmp/gzencode`, then e.g.
`/tmp/gzencode 16000 1 32 < a.raw > a.mp3`.

Checked on a PC (2026-12-15), not yet on a Kindle: 30 seconds of 16 kHz
sound made a 120,528-byte MP3 (MPEG-2 layer 3, 32 kbit/s); the ARM build run
under `qemu-arm-static` wrote the same bytes as the PC build, in half a
second; decoded again with `gzdecode`, the sound matched the original
(correlation 0.998).
