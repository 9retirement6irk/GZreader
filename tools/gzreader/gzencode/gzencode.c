/* gzencode: raw sound in, MP3 out. GZreader's voice notes are recorded as
 * plain 16-bit sound; this makes them an MP3 (about an eighth the size at
 * the rate a voice note is recorded at) before they are sent to Memos.
 *
 *   gzencode <rate> <channels> <kbps> < sound.raw > sound.mp3
 *
 * The sound: signed 16-bit little-endian samples, the channels interleaved,
 * read from standard input until it ends. The MP3 (constant bit rate; MPEG-1,
 * 2 or 2.5 layer 3 by the rate) is written to standard output. Exits 0 when
 * the whole of it was written; 2 for a rate and bit rate MP3 doesn't have
 * together (or a wrong command line); 1 when reading or writing failed.
 *
 * The encoder is Shine (shine/, LGPL-2): fixed-point, so it suits the
 * Kindle's processor. See README.md. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "shine.h"

#ifndef GZ_SHINE_VERSION
#define GZ_SHINE_VERSION "unknown"
#endif

static int usage(void) {
  fprintf(stderr, "gzencode (shine %s)\nusage: gzencode <rate> <channels> <kbps> < s16le > mp3\n", GZ_SHINE_VERSION);
  return 2;
}

static int put(const unsigned char *data, int n) {
  return n <= 0 || fwrite(data, 1, (size_t)n, stdout) == (size_t)n;
}

int main(int argc, char **argv) {
  if (argc != 4) return usage();
  int rate = atoi(argv[1]), channels = atoi(argv[2]), kbps = atoi(argv[3]);
  if (channels < 1 || channels > 2 || rate <= 0 || kbps <= 0) return usage();

  shine_config_t config;
  shine_set_config_mpeg_defaults(&config.mpeg);
  config.wave.samplerate = rate;
  config.wave.channels = channels;
  config.mpeg.bitrate = kbps;
  config.mpeg.mode = channels == 1 ? SHINE_MONO : SHINE_STEREO;
  if (shine_check_config(rate, kbps) < 0) {
    fprintf(stderr, "gzencode: MP3 has no %d Hz at %d kbit/s\n", rate, kbps);
    return 2;
  }
  shine_t s = shine_initialise(&config);
  if (!s) {
    fprintf(stderr, "gzencode: the encoder could not start\n");
    return 2;
  }

  int per_pass = shine_samples_per_pass(s); /* per channel */
  size_t want = (size_t)per_pass * (size_t)channels * 2;
  unsigned char *raw = malloc(want);
  int16_t *pcm = malloc(want);
  if (!raw || !pcm) return 1;

  int ok = 1, written;
  for (;;) {
    size_t got = 0, n;
    while (got < want && (n = fread(raw + got, 1, want - got, stdin)) > 0) got += n;
    if (got == 0) break;
    memset(raw + got, 0, want - got); /* the last pass: silence to its end */
    for (size_t i = 0; i < want / 2; i++)
      pcm[i] = (int16_t)(raw[2 * i] | (raw[2 * i + 1] << 8));
    unsigned char *out = shine_encode_buffer_interleaved(s, pcm, &written);
    if (!out || written < 0 || !put(out, written)) { ok = 0; break; }
    if (got < want) break;
  }
  if (ok) {
    unsigned char *out = shine_flush(s, &written);
    if (out && written > 0 && !put(out, written)) ok = 0;
  }
  if (ferror(stdin) || fflush(stdout) != 0) ok = 0;
  shine_close(s);
  free(raw);
  free(pcm);
  return ok ? 0 : 1;
}
