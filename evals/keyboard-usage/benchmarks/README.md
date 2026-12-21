# Public keyboard benchmarks

How the keyboard's autocorrect and suggestions score on benchmarks other people publish, beside the
systems those benchmarks already score. `public_benchmarks.py` downloads each set at a pinned
revision, replays it key by key through the real engine (`training/replay.sh`) and applies the
benchmark's own scoring rule.

## What exists

A survey of the Hugging Face Hub in December 2026 (datasets, models, Spaces and papers matching
keyboard, autocorrect, typo, spelling, typing, next word and swipe). Two English sets test what a
phone keyboard does and publish other systems' results on fixed items. Both are reproduced here.

| Benchmark                                                                                | What it tests                                                                                                  | Systems it scores                                                               | Here         |
| ---------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------- | ------------ |
| [`MostLime/typing37k-clean`](https://huggingface.co/datasets/MostLime/typing37k-clean)   | 204,000 phone-typed messages with autocorrect off: typos fixed, and correct words wrongly changed              | Keylime, Apple's spell checker, SymSpell, JamSpell, Hunspell, six neural models | `t37k`       |
| [`makes-sense/keyboard-eval`](https://huggingface.co/datasets/makes-sense/keyboard-eval) | The word just ended by Space: repair it or leave it. Keystrokes saved, on chat text, commits and real typos    | macOS's own autocorrect, a 36 KB model, its 5B teacher                          | `msfix`      |
| The same set's `complete` items                                                          | A line cut mid-message: suggest the next characters or stay silent. Keystrokes saved, wrong suggestions costed | macOS's word completion, the same two models                                    | `mscomplete` |

Left out, and why:

| On the Hub                                                                                                                  | Why it is not reproduced                                                                    |
| --------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------- |
| `makes-sense/keyboard-eval`'s `guard` and probe items                                                                       | They test holding a message that has a secret or abuse in it. The keyboard has no such step |
| `futo-org/swipe.futo.org`, `QuanQiuTong/SwipeBench`                                                                         | Swipe typing, which the keyboard does not have                                              |
| `naazimsnh02/aac-abbrev-typing`                                                                                             | Expanding first letters into a sentence, for eye-gaze keyboards                             |
| `ekremcet/turkish-autocorrect-bench`, `so-5699/japanese-flick-typo-correction-benchmark`, `ai-forever/spellcheck_benchmark` | Turkish, Japanese and Russian                                                               |
| `jhu-clsp/jfleg`, and the grammar sets the spelling models report                                                           | Whole-sentence grammar rewriting, not a keyboard's word-by-word decision                    |
| `hypaai/Hypa-Keyboard-English`, `simonko912/autocorrect-16M`, `vishal-burman/moe_misspellings` and similar                  | Training data with generated typos: no fixed test items and no scored systems               |

No set on the Hub records where each tap landed, so none tests a touch model.

## Run

On a Mac with the iPhone simulator, from the repository root. `BLURT_KEYBOARD_WORK` is the working
folder `training/` uses; the sets (about 30 MB) are kept in its `public` folder.

```bash
python3 evals/keyboard-usage/benchmarks/public_benchmarks.py make
```

```bash
REPLAY_FILE="$BLURT_KEYBOARD_WORK/public.json" BUILD=1 evals/keyboard-usage/training/replay.sh - main t37k msfix mscomplete
```

```bash
python3 evals/keyboard-usage/benchmarks/public_benchmarks.py score main
```

`-` replays the models in the repository; a folder name replays the weight file in it. The
replay types about 16,000 messages and takes about 40 minutes.

## Results

The models in the repository on 21 December 2026.

`t37k`, each system given only the words typed so far:

| System                          | Typos fixed | Correct words changed |
| ------------------------------- | ----------- | --------------------- |
| Keylime m2 (published)          | 68.68%      | 0.441%                |
| T5-large-spell (published)      | 54.82%      | 5.42%                 |
| SymSpell, by word (published)   | 46.60%      | 1.616%                |
| Apple spell checker (published) | 46.55%      | 0.138%                |
| JamSpell (published)            | 45.16%      | 0.174%                |
| **Blurt**                       | **43.10%**  | **0.126%**            |
| Hunspell (published)            | 37.48%      | 1.093%                |

Blurt's row is 3,217 of 7,464 typos and 345 of 274,333 correct words.

`msfix`, keystrokes saved per 100 words, then the share of typos repaired and correct words spoiled
per 10,000:

| System                   | Chat (2,997)            | Commits (1,500)         | Real typos (2,136)      |
| ------------------------ | ----------------------- | ----------------------- | ----------------------- |
| makes-sense teacher (5B) | +10.4 · 86.1% · 6.5     | +7.4 · 76.5% · 53.3     | +3.7 · 50.0% · 76.6     |
| makes-sense 36 KB        | +6.9 · 57.8% · 13.0     | +7.0 · 51.9% · 13.3     | +3.9 · 18.4% · 0.0      |
| **Blurt**                | **+3.3 · 48.2% · 39.0** | **+3.0 · 35.2% · 26.7** | **+4.8 · 26.9% · 19.2** |
| macOS built-in           | +1.9 · 60.0% · 84.4     | −7.9 · 53.7% · 200.0    | −5.6 · 46.7% · 172.4    |

`mscomplete` has not been replayed yet.

## How to read them

- **`t37k` is scored on a fifth of the set.** The correction model that shipped until December 2026
  trained on phone typing from the same study, so only its held-out test fold is replayed. The other rows are the
  benchmark's published figures for the whole set, with each system given only the words typed so
  far. Apple's row is the spell checker asked word by word, not the iPhone keyboard.
- **`msfix` and `mscomplete` rows are rescored here from the benchmark's published answers**, on
  exactly the items the engine replayed. The replay cannot carry a line break or a `|`, which drops
  about 1 item in 250. The benchmark's headline assumes 1 word in 50 has a slip.
- **`mscomplete` does not fit a suggestion bar.** It scores one suggestion shown in line, where a
  wrong one costs two keystrokes and silence costs nothing. The keyboard shows three choices above
  the keys and never stays silent, so this takes the first choice that goes on from what is typed
  and counts it as always shown. Read `right` (how often that choice was correct) before the
  keystroke figure.
- **The simulator's spell checker stands in for the phone's.** The engine asks `UITextChecker` for
  some candidates, and the simulator's answers can differ from a device's.
