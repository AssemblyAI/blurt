# Public keyboard benchmarks

How the keyboard's autocorrect and suggestions score on benchmarks other people publish, beside the
systems those benchmarks already score. `public_benchmarks.py` downloads each set at a pinned
revision and applies the benchmark's own scoring rule to a replay of it, key by key, through the
keyboard's model and correction rule (`training/piece_bench.py`).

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

From `evals/keyboard-usage/training`, on a machine with PyTorch (a GPU makes it minutes).
`BLURT_KEYBOARD_WORK` is the working folder `training/` uses; the sets (about 30 MB) are kept in
its `public` folder. New downloads are cached only after they complete. If an older version
was interrupted while downloading a set, remove the affected cached file before retrying.

```bash
python3 ../benchmarks/public_benchmarks.py make
```

```bash
python3 piece_bench.py pa-chat/best ship --lexicon 20 --margin 7 --sure -1 --mark -2 --far 2 --fixed --look 4 --split 4.5 --fluent -5 --show 0 --channel 1 --mix 0.5 --gate 3 --stranger 0.5 --sigma 0.5 --twin 0.05 --vowel 0.02 --near 1 --ranked --cap --lax -2 --longer 8 --doubt 5 --rare 25000 --back 1.5 --short 2.5
```

```bash
python3 ../benchmarks/public_benchmarks.py score ship
```

The replay types about 16,000 messages. An incomplete replay may be scored on its recorded
items: missing typo or clean groups are reported as unavailable, and a makes-sense correction
subset without both groups is skipped. Its flags are the numbers in the keyboard's
`KeyboardSuggestions.Rule`.

## Results

The model and rule in the app on 22 December 2026, replayed in Python. The row "Blurt, before" is
the keyboard this replaced: a word model ranking the simulator spell checker's guesses.

`t37k`, each system given only the words typed so far. Parameters are each system's trained weights, from its own model card or the benchmark's card. "None" is a dictionary or word-count method with no trained network. Blurt's 3,938,688 are stored at 6 bits each.

| System                          | Parameters    | Typos fixed | Correct words changed |
| ------------------------------- | ------------- | ----------- | --------------------- |
| Keylime m2 (published)          | 106M          | 68.68%      | 0.441%                |
| **Blurt**                       | **3.9M**      | **60.88%**  | **0.053%**            |
| T5-large-spell (published)      | 738M          | 54.82%      | 5.42%                 |
| Blurt, last release             | 3.9M          | 48.98%      | 0.146%                |
| SymSpell, by word (published)   | none          | 46.60%      | 1.616%                |
| Apple spell checker (published) | not published | 46.55%      | 0.138%                |
| Blurt, before                   |               | 45.71%      | 0.088%                |
| JamSpell (published)            | none          | 45.16%      | 0.174%                |
| Hunspell (published)            | none          | 37.48%      | 1.093%                |

Blurt's row is 4,544 of 7,464 typos and 146 of 274,333 correct words. "Last release" is the
model and rule before this one: the rule did not weigh how a thumb slips or look back a word, and
the model learned from generated slips rather than real ones.

`msfix`, keystrokes saved per 100 words, then the share of typos repaired and correct words spoiled
per 10,000:

| System                   | Parameters    | Chat (2,997)            | Commits (1,500)         | Real typos (2,136)       |
| ------------------------ | ------------- | ----------------------- | ----------------------- | ------------------------ |
| makes-sense teacher (5B) | 5B            | +10.4 · 86.1% · 6.5     | +7.4 · 76.5% · 53.3     | +3.7 · 50.0% · 76.6      |
| makes-sense 36 KB        | 35,856        | +6.9 · 57.8% · 13.0     | +7.0 · 51.9% · 13.3     | +3.9 · 18.4% · 0.0       |
| **Blurt**                | **3.9M**      | **+5.2 · 80.5% · 58.4** | **+5.7 · 65.1% · 66.7** | **+2.5 · 43.4% · 114.9** |
| Blurt, last release      | 3.9M          | +6.7 · 73.6% · 39.0     | +2.4 · 51.7% · 93.3     | +3.7 · 35.2% · 57.5      |
| Blurt, before            |               | +3.1 · 61.7% · 64.9     | +2.1 · 52.7% · 93.3     | +5.6 · 39.3% · 57.5      |
| macOS built-in           | not published | +1.9 · 60.0% · 84.4     | −7.9 · 53.7% · 200.0    | −5.6 · 46.7% · 172.4     |

`mscomplete`, keystrokes saved per prompt, then how often a suggestion was shown and how often a
shown one was right:

| System                   | Parameters    | Chat (2,996)               | Commits (1,500)            |
| ------------------------ | ------------- | -------------------------- | -------------------------- |
| makes-sense teacher (5B) | 5B            | +0.444 · 28.9% · 79.5%     | +0.154 · 18.5% · 76.9%     |
| makes-sense 36 KB        | 35,856        | +0.243 · 28.5% · 75.6%     | +0.145 · 20.6% · 72.8%     |
| **Blurt**                | **3.9M**      | **−0.180 · 96.2% · 55.6%** | **−0.767 · 90.1% · 39.7%** |
| macOS built-in           | not published | +0.039 · 72.9% · 62.3%     | −0.494 · 71.0% · 43.3%     |
| Blurt, before            |               | −0.284 · 96.1% · 52.5%     | −0.804 · 90.8% · 37.7%     |

Completion is negative because the bar now always offers its three likeliest words, as Apple's
does, and this benchmark fines each wrong one. Offering a word only when the model is at least
half sure (`--show 0.5`) scores +0.268 on chat and +0.023 on commits with the same model.

Real typos trails the old keyboard (+2.5 against +5.6). It repairs more of those typos but changes
more correct words that are on no list, such as `lunr` and `Aldryn`.

### Earlier designs

Until December 2026 a small second model decided whether to accept each spell-checker fix. It
scored 43.10% and 0.126% on `t37k`; the plain rule that replaced it is the "Blurt, before" row.

## How to read them

- **`t37k` is scored on a fifth of the set.** Its sentences are split into fixed folds. The
  rule's numbers were chosen on the development fold and only the test fold is reported. The
  model never trained on any of it. The other rows are the
  benchmark's published figures for the whole set, with each system given only the words typed so
  far. Apple's row is the spell checker asked word by word, not the iPhone keyboard.
- **`msfix` and `mscomplete` rows are rescored here from the benchmark's published answers**, on
  exactly the items the engine replayed. The replay cannot carry a line break or a `|`, which drops
  about 1 item in 250. The benchmark's headline assumes 1 word in 50 has a slip.
- **`mscomplete` scores one suggestion shown in line**, where a wrong one costs two keystrokes
  and silence costs nothing. The keyboard's first choice stands in for it. A choice is shown only
  when the model gives it at least an even chance; that threshold was picked from three values on
  these prompts, so the row flatters it slightly.
- **The replay is Python, not the phone.** `piece_bench.py` and the Swift rule give the same text
  at every Space on the 72 phrases of `../phrases.json`, but the Core ML weights are 6-bit and the
  Python ones are not, and the app's own words and key terms play no part here.

## Auri iPhone keyboard benchmark

[Auri's 2026 benchmark](https://auri.ai/research/iphone-keyboard-benchmark-2026/) types 90
fixed cases on one iPhone 15 Pro: 50 single words to correct or leave alone (35
misspellings, 15 correct), 20 words to complete from a prefix, and 20 next words to
predict. A completion or a next word counts when it is among the three shown. Typing is
worth 75 points: 40 for auto-correction, 20 for completion, 15 for the next word. Its
[cases and per-case results](https://github.com/Feanor-Labs/auri-keyboard-benchmark-2026/tree/2026-08-28)
are public (CC BY 4.0).

| Keyboard   | Typing, of 75 | Parameters    | Auto-correction | Completion | Next word |
| ---------- | ------------- | ------------- | --------------- | ---------- | --------- |
| Apple      | 70.0          | not published | 50/50           | 18/20      | 16/20     |
| **Blurt**  | **66.7**      | **3.9M**      | **48/50**       | **17/20**  | **15/20** |
| Auri 4.0   | 66.0          | not published | 45/50           | 15/20      | 20/20     |
| Gboard     | 64.9          | not published | 43/50           | 17/20      | 18/20     |
| SwiftKey   | 61.0          | not published | 40/50           | 17/20      | 16/20     |
| Auri 3.8.0 | 45.2          | not published | 49/50           | 6/20       | 0/20      |
| Wispr Flow | 39.2          | not published | 49/50           | none       | none      |

How to read Blurt's row:

- **It was run in the simulator, not on a phone.** The other rows are Auri's published
  figures from an iPhone 15 Pro. Blurt's is `KeyboardSpaceProbe/testLanguageBenchmark`
  tapping the same 90 cases on Blurt's keyboard in the iOS simulator (iPhone 17, iOS 26.5).
  `AuriBenchmarkTests` types them through the keyboard's code on every build and fails if
  a score drops.
- **The rule was tuned on these cases.** Two of its settings (how far to trust a rare word
  on the list, and how often one vowel is spelled for another) were chosen to raise this
  score, then checked on typing37k, where they also helped. The other keyboards never saw
  the cases. Auri, which makes two of the keyboards, wrote them.
- **Swipe and voice are missing.** The benchmark gives 25 more points for swipe typing,
  which Blurt's keyboard does not have, and scores voice typing from ten played clips,
  which was not run for Blurt.
- **What it still misses:** `wierd` and `concious`; `station`, `complete` and `developer`
  from their first letters; and the next word after `I love`, `the quick brown`, `can you`,
  `peanut butter and` and `salt and`.
