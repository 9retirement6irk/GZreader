"""Regenerate the multiplayer hives offline from the game's public-domain ENABLE dictionary."""
import json
import random
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "hub"))
from gzhub.solo import SpellingHive  # noqa: E402

with zipfile.ZipFile(ROOT / "docs/games/gzreader-game-words.zip") as z:
    text = z.read("words_en.txt").decode().lower()
    seeds = sorted({line.split()[0].lower() for line in z.read("dictionary_easy_en.txt").decode().splitlines() if line.strip()})
rng = random.Random(72)
rng.shuffle(seeds)
games = {}
for seed in seeds:
    if len(set(seed)) != 7 or not seed.isalpha() or "s" in seed:
        continue
    k = SpellingHive.make(rng, text, [seed])
    if k and 18 <= len(k["words"]) <= 38:
        games[k["letters"]] = k["words"]
    if len(games) == 64:
        break
assert len(games) == 64
(ROOT / "hub/gzhub/shared_hives.json").write_text(json.dumps(games, indent=1) + "\n")
