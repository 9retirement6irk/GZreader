# The game board's dictionary: where it comes from

`dictionary_easy_en.txt` and `dictionary_hard_en.txt` are the words the game
board's "The dictionary…" theme draws from: 4,000 everyday English words and
4,000 less common ones, each with a short definition used as its crossword
clue. They are built by `tools/gzreader/build-game-dictionary.py`.

## Open English WordNet

The words and their definitions are from **Open English WordNet** 2025
(https://github.com/globalwordnet/english-wordnet, https://en-word.net/),
licensed under the Creative Commons Attribution 4.0 International License
(https://creativecommons.org/licenses/by/4.0/). The definitions are changed:
shortened to their first clause, brackets removed, and given a capital letter.

Open English WordNet is derived from Princeton WordNet 3.0:

> WordNet 3.0 Copyright 2006 by Princeton University. All rights reserved.
> THIS SOFTWARE AND DATABASE IS PROVIDED "AS IS" AND PRINCETON UNIVERSITY MAKES
> NO REPRESENTATIONS OR WARRANTIES, EXPRESS OR IMPLIED.

## Which words are everyday

How common a word is comes from the size groups of the word list in
`../handwriting/hwr_words_en.txt` (SCOWL by Kevin Atkinson, by way of Ink
Away; see `../handwriting/NOTICE.md`).

## Word Tiles' word list

`words_en.txt` is the words Word Tiles accepts: the ENABLE word list
(Enhanced North American Benchmark Lexicon, version 1, by Alan Beale and
M. Cooper), which is in the public domain, with the words of 2 to 15
letters kept. The computer opponent plays only everyday words: those also
in `../handwriting/hwr_words_en.txt`.
