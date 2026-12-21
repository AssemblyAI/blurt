# English typing data

The iPhone app and keyboard bundle `App/BlurtiOS/BlurtKeyboard/EnglishUsage.txt`.
It contains word frequencies and ranked continuations. The keyboard reads it
locally and never learns from the user's documents.

## Rebuild

From the repository root, with Python 3.11 or 3.12 and uv installed, run

```bash
curl --fail --location https://huggingface.co/datasets/allenai/soda/resolve/fdc848ab0183208ea7808206c91c724414d0a071/train.parquet --output /tmp/soda-train.parquet
uv run --python 3.11 evals/keyboard-usage/english_usage.py /tmp/soda-train.parquet > /tmp/EnglishUsage.txt
cmp /tmp/EnglishUsage.txt App/BlurtiOS/BlurtKeyboard/EnglishUsage.txt
```

The generator checks the SHA-256 before reading the data. It uses the first
80,000 rows of the training split, taking the narrative and at most five turns
per conversation. It replaces the named participants with a placeholder.
Every word seen at least 60 times enters the vocabulary. A word keeps an
initial capital if at least 95% of its occurrences have one. The generator
applies the same rules to single letters and contractions as to other tokens.
The first rows store
the word and four times its base-two log frequency, rounded. Row numbers
starting at one give each word its ID. Zero represents a name in the input
and is never offered as a suggestion. Later rows map one or two space-separated
IDs to a tab and the ranked continuation IDs. The two-word list gets priority,
then the single-word list fills remaining slots.

The source is [SODA, Kim et al. (2023)](https://huggingface.co/datasets/allenai/soda),
licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
The generated file includes attribution. The resource contains the resulting vocabulary, frequency weights and ranks.
The keyboard uses these for next-word prediction and spelling fallback.
UIKit supplies partial-word completions using up to 192 preceding characters.
The public evaluation cases are never inputs to the generator.

## Checking typing quality

[Kebbie](https://github.com/sam-sandpaper/kebbie/tree/51ed220cdb137c9b17138a182731a74bac0d6670)
uses a different file, SODA's test split. The local comparison used its
100-sentence CLI setting, shuffle seed 31, noise seed 42 and English US layout.
The noise model's original download was unavailable. The
[archived English typo corpus](https://s3.us-east-2.amazonaws.com/gluon-ocr/models/typo-corpus-r1.txt)
reproduced the published counts of 2,531 typed words, 328 typos, 2,426 partial
words and 2,436 next-word queries.

The test adapter passed only the preceding text and typed letters to
`KeyboardSuggestions` on iOS 26.5, with straight apostrophes and automatic
capitalization disabled. It scored what Space committed and up to three
displayed choices, including the literal slot. Kebbie supplies the correct
context before each query. It also assigns a quarter of its score to swiping.
That component is zero for Blurt and every keyboard in the archived results.

These are engine comparisons. The adapter does not measure physical touches,
keyboard layout, or latency. The public sample was used for development.
For a separate sample, change the shuffle seed to 1309 and request 200
sentences. For actual keyboard interaction, use the
[Space probe](../../App/BlurtiOS/DESIGN.md#keys).

## Multiword autocorrection

All build configurations use the bundled correction Transformer. UIKit and
dictionary lookups supply proposed edits. The verifier scores a proposal
against keeping the typed text before the next Space. For a misspelling whose
leading proposal it rejects, it also scores the checker's other guesses and
nearby words the predictor expects. An incomplete or
incompatible model bundle leaves spelling suggestions available to tap.

Train the [next-word model](next_word.ipynb) first and the [verifier](edit.ipynb)
second. The first notebook also prepares the conversation data for both.
The weights now in the app come from the scripts in [`training/`](training/README.md),
which start from what the notebooks prepare. They use local working directories outside the app. No training tool runs
inside the extension.

[`benchmarks/`](benchmarks/README.md) scores the engine on the public keyboard benchmarks, beside
the systems they publish.

Run on a Mac with Xcode and an iPhone simulator that has both English (US)
QWERTY and Blurt enabled. Turn off the simulated hardware keyboard, leave
Auto-Correction on, and use the same dictionary settings for both passes.
The probe uses a fresh field with automatic capitalization off for every
phrase. It never resets a simulator's dictionary.

```bash
uv sync --project evals --locked
BLURT_SIM_DEVICE="iPhone 17" scripts/ios-phrases.sh dev
BLURT_SIM_DEVICE="iPhone 17" scripts/ios-phrases.sh test
```

[phrases.json](./phrases.json) contains 24 development and 48 separate test
phrases written for this evaluation. Each split includes missing spaces,
misplaced or extra spaces, multiple slips, real words in the wrong context
and one-third clean controls. The two splits share neither exact inputs nor
target phrases. The cases are short and deliberately difficult. Their error
rate is much higher than in typical messages. Neither split trains the model.

`KeyboardPhraseProbe` taps the letters and every Space on the actual keyboards.
It feeds each keyboard its own previous output. No prefix, expected answer
or subsequent word is given to either keyboard. Each input letter is checked
against the field. A missing tap is logged. Incorrect input or a missing Space
fails the run. The probe records the entire field after every Space, preserving
case, apostrophes and trailing spaces.

- **Steps** counts matching field values after individual Space taps.
- **Traces** counts phrases that match Apple at every step. **Finals** only
  checks agreement at the last Space.
- **Exact** scores each final field against the independent target plus one
  space. On clean cases, a miss means the keyboard changed correct text.
  Wins and losses count cases where only one keyboard hit the target.
- **Clean at every Space** counts clean phrases left untouched throughout,
  even if a later revision would have fixed an unwanted change.
- **Revisions** counts steps that alter previously committed text. An identical
  revision requires both keyboards to revise at the same step and agree on the result.

The runner also compares Space timing. The debug host stamps its last
`editingChanged` event using the same monotonic clock as the UI test.
Timing starts just before the coordinate tap, after resolving the Space key,
and ends at that host timestamp. The subsequent wait and field read are
outside the interval. The command fails if Blurt exceeds Apple at either
the median or p95 (nearest rank, no discarded outliers). This includes
XCTest event delivery and simulator scheduling. A pass measures that run
only. It cannot establish physical touch-to-display latency or isolate Apple's
model inference time. Compare on an idle machine and record the runtime,
device and keyboard settings.

To rescore saved output, pass the same log twice for a combined run, or
separate logs for the two keyboards. The scorer rejects incomplete and
duplicate traces. For an interrupted probe, the test runner environment
variable `TEST_RUNNER_BLURT_PHRASE_OFFSET` starts at the zero-based index of
the first unscored phrase. Combine only complete rows from the same setup.

```bash
evals/.venv/bin/python evals/keyboard-usage/phrases.py test apple.log blurt.log
```

For faster iteration, `KeyboardPhraseTests/replay` runs each key through
`KeyboardSuggestions` with a fake document proxy, UIKit's real checker and
the next-word model from the bundled keyboard extension.
It defaults to the development split. Pass the test console output as the
second file with `--candidate Engine`. Its `ENGINE_NS` timings cover one
keystroke through correction, insertion and suggestion refresh in the test
host. This path omits the extension and cannot pass the paired latency gate.

### First paired run

These measurements describe the initial experiment on the keyboard from
PR #720, before the prediction changes in #726 and #728. Rerun the paired
probe to measure the current keyboard.

On the iOS 26.5 simulator the candidate matched Apple's field after 121 of
143 Space taps, throughout 37 of 48 phrases and at the end of 38. The
table scores both keyboards against the independent targets on the test split.

| Measure                         | Apple | Blurt |
| ------------------------------- | ----: | ----: |
| Restored missing spaces         |   8/8 |   8/8 |
| Fixed misplaced or extra spaces |   2/8 |   5/8 |
| Fixed multiple slips            |   6/8 |   4/8 |
| Fixed errors in context         |   4/8 |   2/8 |
| Clean at every Space            | 15/16 | 16/16 |
| Correct final text overall      | 36/48 | 35/48 |

**The speed check failed.** Median and p95 were 187 and 328 ms for Apple,
296 and 476 ms for Blurt. The Mac was heavily loaded. Apple ran first and
resumed twice after interrupted inputs. Blurt retried three missed letters.
The run retained every scored Space. Even on clean phrases the medians
differed (173 and 332 ms). Repeat on an idle system before attributing the
gap to any particular part of the keyboard.

In a separate run under lighter load, the installed keyboards typed the 24
development phrases. Blurt matched Apple at every Space on 21 phrases and
reached 22 targets to Apple's 21. The speed check failed again. Across 68
taps per keyboard, Apple measured 150 ms median and 162 ms p95, Blurt 235 ms
and 311 ms. These phrases informed the model's design, so their scores stay
separate from the test split.

### Model and prior art

[Apple describes](https://developer.apple.com/videos/play/wwdc2023/101/)
a transformer that uses context while typing. We measure behavior at word
boundaries. Blurt approximates it with a bidirectional Transformer that scores
proposals from UIKit and the local dictionary. It evaluates at most 16 letters for spacing,
checks adjacent keys against ranked continuations and keeps the previous
Space commit in memory for one more word. All candidate scoring happens
before the user presses Space. There is no new runtime, network call or
download in the keyboard.

Three Hugging Face projects informed the design.

- [Keylime m1](https://huggingface.co/MostLime/keylime-m1-preview) reuses
  left context and scores candidate words. Its 34M-parameter decoder uses
  ONNX Runtime. Blurt reuses its existing continuation index.
- [MindType Tiny](https://huggingface.co/Mindscend/mindtype-tagger-tiny-v1.6)
  uses a single-pass edit tagger, a bias toward keeping text and separate
  measures for unwanted corrections. It also offers an iOS Core ML package.
- [Typing37k cleaned](https://huggingface.co/datasets/MostLime/typing37k-clean)
  supplies mobile typing examples aligned by word. It requires equal word
  counts, which excludes common missing and extra spaces. Those cases have
  dedicated groups here.

None of those model cards establishes latency relative to the Apple keyboard
on this workload. The paired probe measures it directly.
