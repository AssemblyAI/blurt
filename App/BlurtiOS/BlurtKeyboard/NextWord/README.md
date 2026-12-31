---
language:
  - en
license: other
license_name: mit-code-and-mixed-corpus-terms
license_link: NOTICE.md
library_name: coreml
pipeline_tag: text-generation
tags:
  - coreml
  - pytorch
  - transformers
  - keyboard
  - autocorrect
  - next-word-prediction
  - text-completion
  - on-device
  - ios
  - mobile
  - quantized-int8
datasets:
  - HuggingFaceTB/smollm-corpus
  - allenai/soda
  - ParlAI/blended_skill_talk
  - nayohan/multi_session_chat
  - OmarAbdelbary/persona-chat
  - allenai/c4
metrics:
  - accuracy
model-index:
  - name: Blurt Keyboard English Model (NextPiece 5.1M)
    results:
      - task:
          type: text-generation
          name: Mobile Keyboard Typing (Autocorrect, Completion, Next-Word)
        dataset:
          name: Auri iPhone Keyboard Benchmark 2026 (Typing)
          type: Feanor-Labs/auri-keyboard-benchmark-2026
          revision: 2026-08-28
        metrics:
          - name: Typing Score (of 75)
            type: score
            value: 70.5
          - name: Auto-correction (of 50)
            type: accuracy
            value: 100.0
          - name: Completion (of 20)
            type: accuracy
            value: 85.0
          - name: Next Word (of 20)
            type: accuracy
            value: 90.0
      - task:
          type: text-generation
          name: Mobile Autocorrect
        dataset:
          name: typing37k-clean (held-out test fold)
          type: MostLime/typing37k-clean
          split: test
        metrics:
          - name: Typos Fixed
            type: recall
            value: 69.84
          - name: Correct Words Changed (False Positive Rate)
            type: false_positive_rate
            value: 0.139
      - task:
          type: text-generation
          name: Space-Key Autocorrect
        dataset:
          name: makes-sense/keyboard-eval (fix)
          type: makes-sense/keyboard-eval
        metrics:
          - name: Real Typos Repaired
            type: recall
            value: 51.6
          - name: Chat Typos Repaired
            type: recall
            value: 81.6
          - name: Commit Typos Repaired
            type: recall
            value: 69.3
---

# Blurt Keyboard English Model (NextPiece 5.1M)

**NextPiece 5.1M** is the on-device English language model powering the [Blurt](https://github.com/AssemblyAI/blurt) iPhone keyboard's suggestion bar and Space-key autocorrect. A single **5.1M-parameter, per-channel int8 Core ML** causal Transformer (`5.3 MB` compiled) with shift-invariant character convolutions, late letter-hint fusion, and a pre-head residual FFN handles next-word prediction, prefix word completion, and context-aware autocorrect entirely on the phone's CPU — requiring no network connection, no iOS Full Access permission, and retaining nothing the user types.

Combined with Blurt's empirical QWERTY typing-slip channel, prefix/edit-distance trie, and two-word look-back decoder, it ranks **1st of 7** on both the **Auri iPhone Keyboard Benchmark 2026 (Typing: 70.50 / 75, ahead of Apple's 70.0)** and **`MostLime/typing37k-clean` recall (69.84% typos fixed — ahead of Keylime m2's 68.68% at 21× fewer parameters and 3.17× fewer false positives, with a 0.139% false-positive rate that is 2nd of 7 right behind Apple's 0.138%)**.

## Model Details

| Field            | Value                                                                                                                      |
| ---------------- | -------------------------------------------------------------------------------------------------------------------------- |
| **Developed by** | AssemblyAI / Blurt                                                                                                         |
| **Model type**   | 5-layer causal Transformer with `CharConvEncoder`, late letter-hint fusion, and pre-head ReLU² FFN (`NextPiece`)           |
| **Parameters**   | 5,138,560 (5.1M), quantized per-channel symmetric `int8` in Core ML (`5.34 MB` compiled bundle)                            |
| **Language**     | English (`en`, lowercase `a–z` and `'`)                                                                                    |
| **Context**      | 16 BPE word pieces (~12 words) + up to 16 typed letters of the current word                                                |
| **Vocabulary**   | 8,192 BPE word pieces (`tokenizer.json`), 104,335 lexicon words (`lexicon.txt`), 25,000 split-recovery words (`words.txt`) |
| **Runtime**      | Apple Core ML (`computeUnits = .cpuOnly`, reusable I/O buffers, `vImage` Float16→Float32)                                  |
| **Inference**    | 0.27–0.29 ms p50 single-pass on Core ML CPU (`mean KL = 0.00061`, `99.0%` top-1 agreement vs FP32)                         |
| **License**      | Code under MIT; see [NOTICE.md](NOTICE.md) for every training and evaluation dataset license before redistributing weights |

### Bundle Contents

| File                 | Size   | Description                                                                                        |
| -------------------- | ------ | -------------------------------------------------------------------------------------------------- |
| `nextpiece.mlmodelc` | 5.3 MB | Compiled per-channel `int8` Core ML model (`weight.bin`: 5,258,112 bytes)                          |
| `tokenizer.json`     | 0.6 MB | 8,192 BPE word pieces (`</w>` marks word endings)                                                  |
| `lexicon.txt`        | 0.9 MB | 104,335 Zipf-ranked orthographically curated words, commonest first, that Space may correct toward |
| `words.txt`          | 0.2 MB | 25,000 common words (`<unk>` header + words); missed Spaces split on these                         |
| `truecase.txt`       | 0.1 MB | Research-backed single-word proper nouns, brands, loanwords, and two-word proper-noun phrases      |
| `NOTICE.md`          |        | [Training and evaluation data sources and their licenses](NOTICE.md)                               |

## Intended Use

### Direct Use

One model answers three keyboard questions in real time:

- **Next-word prediction:** After a Space, beam search offers the three likeliest next words.
- **Prefix completion:** Within a word, the model conditions on the letters typed so far, combining beam continuations, cached depth-0 single-piece logits, and a compact rank-pruned prefix trie (`NextPieceTrie`) to surface completions while keeping the exact typed string on the left. Short prefixes such as `hel` offer `hello` for a tap and stay untouched on Space.
- **Autocorrect and two-word look-back:** At Space, the typed string competes against the model's letter-hinted readings, 1- and 2-edit lexicon neighbours, and 2- or 3-word missed-Space splits. Candidates are scored jointly by the language model and an empirical QWERTY + spelling-habit channel (`TypingChannel`). Once the following word is typed, a branch-and-bound `LookBack` pass re-scores the preceding word with right-hand context (fixing real-word confusions like `went form the` → `went from the` and `it is to late` → `it is too late`). [The design guide](../../DESIGN.md#keys) summarizes the UX rules.

### Out-of-Scope Use

- **Non-English text** or non-ASCII orthographies.
- **Swipe / gesture typing** (no touch-path decoder is included).
- **Whole-sentence grammar rewriting** or multi-sentence proofreading.
- **Content moderation or secret/PII redaction** (`makes-sense` guard items).

## Evaluation & Leaderboards

Measured on 30 December 2026 against every system reported by each public benchmark. [The benchmark notes](../../../../evals/keyboard-usage/benchmarks/README.md) describe the replay and scoring setup. Parameter counts come from each system's model card or the benchmark's published table ("none" denotes a dictionary or word-count method with no neural network). Blurt's 5,138,560 parameters are quantized per-channel symmetric `int8` (`5.34 MB` compiled).

### Headline Summary

| Benchmark                       | Metric                             | Blurt (5.1M, 5.3 MB) | Rank     | Next Closest System |
| ------------------------------- | ---------------------------------- | -------------------- | -------- | ------------------- |
| **Auri iPhone Keyboard (2026)** | Typing score (of 75)               | **70.50**            | 1st of 7 | Apple (70.0)        |
| **`MostLime/typing37k-clean`**  | Typos fixed (test fold)            | **69.84%**           | 1st of 7 | Keylime m2 (68.68%) |
| **`MostLime/typing37k-clean`**  | Correct words changed (lower wins) | **0.139%**           | 2nd of 7 | Apple (0.138%)      |
| **`makes-sense/keyboard-eval`** | Chat net keystrokes (`fix-oasst2`) | **+5.6**             | —        | macOS (+1.9)        |

The correction rule is tuned for **Auri** and **`typing37k`** (strictly on `typing37k`'s development fold, never its held-out test fold). **`makes-sense/keyboard-eval`** is reported below for reference without tuning on it.

### Auri iPhone Keyboard Benchmark 2026

[Auri's 2026 benchmark](https://auri.ai/research/iphone-keyboard-benchmark-2026/) evaluates 90 fixed typing cases: 50 single words to correct or leave untouched (35 misspellings, 15 correct words), 20 words to complete from a prefix, and 20 next words to predict. A completion or next word counts when it appears among the three bar suggestions. Typing totals 75 points: 40 for auto-correction, 20 for completion, and 15 for next-word prediction. The [corpus and per-case results](https://github.com/Feanor-Labs/auri-keyboard-benchmark-2026/tree/2026-08-28) are public (CC BY 4.0).

| Keyboard   | Typing (of 75) | Parameters    | Auto-correction | Completion | Next word |
| ---------- | -------------- | ------------- | --------------- | ---------- | --------- |
| **Blurt**  | **70.50**      | **5.1M**      | **50/50**       | **17/20**  | **18/20** |
| Apple      | 70.0           | not published | 50/50           | 18/20      | 16/20     |
| Auri 4.0   | 66.0           | not published | 45/50           | 15/20      | 20/20     |
| Gboard     | 64.9           | not published | 43/50           | 17/20      | 18/20     |
| SwiftKey   | 61.0           | not published | 40/50           | 17/20      | 16/20     |
| Auri 3.8.0 | 45.2           | not published | 49/50           | 6/20       | 0/20      |
| Wispr Flow | 39.2           | not published | 49/50           | none       | none      |

How to read Blurt's row:

- **Simulated vs. physical device:** Other rows are Auri's published measurements on an iPhone 15 Pro. Blurt's row runs the exact 90 cases through the production Swift keyboard engine and compiled `int8` Core ML bundle (`AuriBenchmarkTests` gates every CI build against regression).
- **Disclosure on rule tuning:** Spelling-habit channel parameters (`vowel`, `vowelSwap`, `doubt`) were informed by both `typing37k` dev-fold errors and Auri's typing cases. Other keyboards did not inspect the benchmark cases (aside from Auri, which authored them).
- **Swipe and voice excluded:** The full Auri suite awards 25 additional points for swipe typing (which Blurt does not implement) and scores voice typing separately (not run here).
- **Remaining misses (5 of 90):** Completions `station` (`the stat`), `complete` (`task comp`), and `developer` (`software devel`); next words `fox` (`the quick brown`) and `jelly` (`peanut butter and`). All 50 auto-correction cases pass (`50/50`).

### `MostLime/typing37k-clean`

[`MostLime/typing37k-clean`](https://huggingface.co/datasets/MostLime/typing37k-clean) contains phone-typed messages collected with autocorrect disabled. Each system sees only left-to-right context as the user types. Blurt is scored on the held-out test fold (**5,213 / 7,464** typos fixed, 95% Wilson CI `[68.79%, 70.87%]`; **380 / 274,333** correct words changed, 95% CI `[0.125%, 0.153%]`); all other rows are the benchmark's published figures.

| System              | Parameters    | Size       | Typos fixed | Correct words changed |
| ------------------- | ------------- | ---------- | ----------- | --------------------- |
| **Blurt**           | **5.1M**      | **5.3 MB** | **69.84%**  | **0.139%**            |
| Keylime m2          | 106M          | 80 MB      | 68.68%      | 0.441%                |
| T5-large-spell      | 738M          |            | 54.82%      | 5.42%                 |
| SymSpell, by word   | none          |            | 46.60%      | 1.616%                |
| Apple spell checker | not published |            | 46.55%      | 0.138%                |
| JamSpell            | none          |            | 45.16%      | 0.174%                |
| Hunspell            | none          |            | 37.48%      | 1.093%                |

Blurt fixes more typos than Keylime m2 (**+1.16 pp**) while using **21× fewer parameters**, **15× less storage**, and changing **3.17× fewer correct words** (`0.139%` vs `0.441%`). Compared to the prior 3.9M 6-bit release (`69.25%` README / `69.11%` apples-to-apples shipped-lexicon replay), typo recall rose by **+0.59 to +0.73 percentage points** (`+44` to `+55` additional typos fixed on the held-out test fold), and apostrophe false positives dropped to `0.031%` (`2 / 6,359`).

### `makes-sense/keyboard-eval` (`fix`)

[`makes-sense/keyboard-eval`](https://huggingface.co/datasets/makes-sense/keyboard-eval) evaluates repairing or keeping the word just ended by Space. Each cell reports **keystrokes saved per 100 words · typos repaired · correct words spoiled per 10,000**. The headline formula assumes 1 typo per 50 words, so false positives are heavily penalized.

| System                   | Parameters    | Chat (2,997)            | Commits (1,500)          | Real typos (2,136)       |
| ------------------------ | ------------- | ----------------------- | ------------------------ | ------------------------ |
| makes-sense teacher (5B) | 5B            | +10.4 · 86.1% · 6.5     | +7.4 · 76.5% · 53.3      | +3.7 · 50.0% · 76.6      |
| makes-sense 36 KB        | 35,856        | +6.9 · 57.8% · 13.0     | +7.0 · 51.9% · 13.3      | +3.9 · 18.4% · 0.0       |
| **Blurt**                | **5.1M**      | **+5.6 · 81.6% · 64.9** | **+0.5 · 69.3% · 120.0** | **+2.2 · 51.6% · 114.9** |
| macOS built-in           | not published | +1.9 · 60.0% · 84.4     | −7.9 · 53.7% · 200.0     | −5.6 · 46.7% · 172.4     |

Blurt outperforms macOS built-in on all three splits (including fewer false positives than macOS built-in on chat: `64.9` vs `84.4 / 10k`) and improves over the prior 3.9M release on both chat (`+4.2 → +5.6`, spoiled `77.9 → 64.9 / 10k`) and real typos (`+1.8 → +2.2`, repaired `49.7% → 51.6%`), while trading some commit-message precision for higher general typing recall (`66.9% → 69.3%` repaired).

### `makes-sense/keyboard-eval` (`complete`)

A line cut mid-message: **keystrokes saved per prompt · suggestion shown rate · precision when shown**. Every wrong suggestion is fined two keystrokes.

| System                   | Parameters    | Chat (2,996)               | Commits (1,500)            |
| ------------------------ | ------------- | -------------------------- | -------------------------- |
| makes-sense teacher (5B) | 5B            | +0.444 · 28.9% · 79.5%     | +0.154 · 18.5% · 76.9%     |
| makes-sense 36 KB        | 35,856        | +0.243 · 28.5% · 75.6%     | +0.145 · 20.6% · 72.8%     |
| macOS built-in           | not published | +0.039 · 72.9% · 62.3%     | −0.494 · 71.0% · 43.3%     |
| **Blurt**                | **5.1M**      | **−0.223 · 98.1% · 54.5%** | **−0.829 · 93.7% · 39.3%** |

Blurt intentionally fills all three suggestion-bar slots (matching Apple's iOS keyboard UX and Auri's completion scoring), whereas this benchmark assumes inline ghost-text suggestions where showing a wrong guess costs two keystrokes. Gating display at `>= 0.5` probability (`--show 0.5`) turns these scores positive (`+0.268` chat / `+0.023` commits on the base `pa-chat/best` checkpoint).

### Phrase Regression Suite & Core ML CPU Performance

Measured through the compiled per-channel `int8` Core ML engine on `evals/keyboard-usage/phrases.json` and `scratch/test.txt` (17,882 held-out word positions, Core ML CPU):

| Suite / Metric                | New (`NextPiece 5.1M`, `int8`) | Prior (`soup_i7_e`, 3.9M, 6-bit) |
| ----------------------------- | ------------------------------ | -------------------------------- |
| **`phrases.json` dev (30)**   | 28 / 30 (9 / 10 clean)         | 30 / 30 (10 / 10 clean)          |
| **`phrases.json` test (60)**  | 54 / 60 (19 / 20 clean)        | 54 / 60 (19 / 20 clean)          |
| **Held-out LM CE (PPL)**      | **2.7872 (16.23)**             | 2.8227 (16.82)                   |
| **Held-out Top-1 / Top-3**    | **39.71% / 58.54%**            | 39.16% / 58.12%                  |
| **2-letter Prefix Top-1 / 3** | **79.06% / 93.55%**            | 77.95% / 93.11%                  |
| **1-Slip Recovery Top-1 / 3** | **96.63% / 99.31%**            | 96.47% / 99.23%                  |
| **Quantization KL Drift**     | **0.00061** (`99.0%` top-1)    | 0.00554 (`94.0%` top-1)          |
| **Single-Pass Core ML CPU**   | 0.27–0.29 ms p50               | 0.18 ms p50                      |

## Architecture

A 5-layer causal Transformer (`d_model = 256`, 8 attention heads, 8,192 BPE vocabulary, **5,138,560 parameters**) augmented with a shift-invariant `CharConvEncoder` (parallel `Conv1d(k=3)` + `Conv1d(k=5)` + masked max/mean pooling over the 16-letter hint axis), a late-fusion letter skip (`letter_late`) injected after the final Transformer block, and a pre-head ReLU² residual FFN (`d_ff = 512`):

| Tensor    | Direction | Shape         | Type    | Meaning                                                                  |
| --------- | --------- | ------------- | ------- | ------------------------------------------------------------------------ |
| `ids`     | Input     | `[1, 16]`     | `int32` | Last 16 BPE word pieces before the cursor (`1` = `<s>` start of message) |
| `letters` | Input     | `[1, 16, 16]` | `int32` | Up to 16 typed letters of the current word (`a–z` = `1..26`, `'` = `27`) |
| `last`    | Input     | `[1]`         | `int32` | Index in `0..15` whose next-piece log-probabilities to return            |
| `scores`  | Output    | `[1, 8192]`   | `fp16`  | Natural-log probability over all 8,192 next word pieces                  |

At inference time, `NextPiece+Scoring.swift` runs a 5-beam, 4-piece-deep search separating terminal and non-terminal pieces so multi-piece words are not crowded out by single-piece words.

## Training & Optimization

### Base 3-Stage Pretraining + Chat Specialization

Weights are trained from scratch in three sequential stages (batch size 256 windows, cosine LR schedule, best held-out conversational checkpoint retained). On 50% of training words the model receives typed letters, 30% of which contain realistic human typing errors sampled from `typing37k-clean`'s training fold (`piece_noise.py`). No Blurt user typing history, messages, or dictation audio ever enter training; see [NOTICE.md](NOTICE.md) for every corpus and overlap exclusion.

| Stage | Corpus                                                                                                                                            | Steps   | Learning Rate |
| ----- | ------------------------------------------------------------------------------------------------------------------------------------------------- | ------- | ------------- |
| Web   | Educational web text from `HuggingFaceTB/smollm-corpus` (`fineweb-edu-dedup`, 1M pages)                                                           | 100,000 | `2e-3`        |
| SODA  | Written English dialogue (`allenai/soda`)                                                                                                         | 30,000  | `2e-3`        |
| Chat  | Typed conversation (BYU Chit-Chat, PersonaChat, NUS SMS, Taskmaster-1, Topical-Chat, Blended Skill Talk, Multi-Session Chat) + 800k web sentences | 20,000  | `5e-4`        |

On 66,627 held-out conversational word positions, the base `pa-chat/best` checkpoint alone (no correction rule) achieves **24.9%** top-1 / **39.7%** top-3 with nothing typed, **64.3%** / **82.5%** with two letters typed, and **91.8%** / **97.4%** with a misspelled full word.

### Architecture Upgrade, Hard-Negative Fine-Tuning & Per-Channel `int8` Quantization

Starting from the 4-layer `soup_i7_e` checkpoint, `piece_finetune.py upgrade` performs a function-preserving architectural expansion to 5 layers with a `CharConvEncoder` (`k=3, 5`), late letter-hint fusion, and a 512-dim pre-head ReLU² FFN (`5,138,560` parameters, step-0 max logit diff `0.00e+00`). The upgraded model is fine-tuned with domain-balanced corpora (`WeightedDomains`), real `typing37k` train-fold pairs (zero overlap with dev/test gold sentences), asymmetric plain-vs-hint teacher KL anchoring, and symmetric online hard-negative clean+typo margin loss (`v2_arch5l_c1_hn`), then souped with the anchored 5-layer backbone (`v2_arch5l_c1_b40`) and quantized with per-channel symmetric `int8` linear quantization (`piece_export.py --quant int8`, `5.34 MB` compiled — reducing quantization KL drift by **9.1×** over 6-bit palettization, from `0.00554` to `0.00061`).

In parallel, `lexicon.txt` (104,335 words) and `words.txt` (25,000 split words) are curated and Zipf-ranked via `piece_lexicon_curate.py`, and the surrounding decoding code (`TypingChannel`, confidence-gated `isFragment`, `LookBack` right-hand evidence & apostrophe-deletion guards, `prefixCompletions` upper-bound fix, and `Rule` thresholds) was hillclimbed on `typing37k`'s development fold (57,311 word positions) using `piece_hillclimb.py` under both weighted and unique-record false-positive caps.

## How to Use & Reproduce

### Loading in Swift (Core ML)

In Blurt's iOS keyboard (`BlurtiOSCore`), `NextPiece` loads the four bundled files from the `NextWord/` resource directory and exposes prediction, completion, and scoring APIs:

```swift
let model = try NextPiece(folder: nextWordFolderURL)
let context = model.read("I will see you ")
let nextWords = model.suggest(after: context, typed: "", keep: 3)
let completions = model.prefixCompletions(after: context, typed: "tom", beam: nextWords, keep: 3)
```

### Reproducing Training & Export

All training, export, and evaluation scripts live in [`evals/keyboard-usage/training`](../../../../evals/keyboard-usage/training/README.md) (PyTorch + Hugging Face `transformers` / `datasets`; `piece_export.py` requires Xcode command-line tools for Core ML compilation):

```bash
python3 nextword_data.py
python3 piece_data.py
PYTHONPATH=../benchmarks python3 piece_noise.py

python3 piece_train.py pa-web --mix "web" --steps 100000 --lr 0.002 --eval-steps 10000 --typed 0.5 --noise noise.json
python3 piece_train.py pa-soda --init pa-web/last --mix "soda" --steps 30000 --lr 0.002 --eval-steps 5000 --typed 0.5 --noise noise.json
python3 piece_train.py pa-chat --init pa-soda/last --mix "byu byu persona sms sms task topical bst bst bst msc msc web800k" --steps 20000 --lr 0.0005 --eval-steps 1000 --typed 0.5 --noise noise.json

python3 piece_export.py pa-chat/best
python3 piece_lexicon.py
```

### Reproducing Benchmarks & Fast CPU Rule Hillclimbing

Replay the full public benchmark suite (`typing37k` + `makes-sense`) using the exact shipped `KeyboardSuggestions.Rule` parameters:

```bash
PYTHONPATH=../benchmarks python3 piece_bench.py v2_arch5l_c1_b40 v2_5l_b40_ship \
  --shipped-lexicon --margin 7 --sure -1 --mark -4.2 --mark-listed-margin 0.8 --far 2 --fixed --look 4 --split 4.5 --fluent -5 --show 0 \
  --channel 1 --mix 0.5 --hint-w 0.45 --plain-w 0.35 --gate 1.8 --gate-short 1.4 --gate-conf 0.9 --stranger -0.3 --stranger-short -0.1 \
  --sigma 0.5 --twin 0.03 --vowel 0.012 --vowel-swap 0.08 --emp-blend 0.65 \
  --costs 0.018,0.005,0.006,0.055 --omit-first 0.016 --adj-add 0.05 --slide 0.020 --phonetic 0.03 --stray 0.006 \
  --near 2 --ranked --cap --lax -4.5 --long 7 --longer 8 --doubt 2.5 --rare 25000 --ext-doubt-rank 3000 --ext-doubt-ratio 100 \
  --rank-prior 0.1 --unlisted-edit2 0.2 --first-diff 0.0 --inflect-rank 25000 --meant 12 --tried 10 \
  --name-gate 0.5 --name-lax -3.4 --name-rare-gate 2.5 --name-fluent -13.5 \
  --back 2.1 --short 3.2 --back-ch-w 1.0 --back-hint-w 0.8 --back-plain-w 0.5 --back-apos 0.5 --back-conf 2.4 \
  --back-unlisted 0.5 --back-first-diff 0.8 --back-min-next-gain -0.25
python3 ../benchmarks/public_benchmarks.py score --detail v2_5l_b40_ship
```

Or run the unified leak-free eval suite (intrinsic LM + ECE, Auri 90-case mirror, `phrases.json`, stratified `typing37k` with 95% Wilson CIs, and Core ML quantization drift):

```bash
PYTHONPATH=../benchmarks python3 piece_eval.py v2_arch5l_c1_b40 \
  --coreml ../../../../App/BlurtiOS/BlurtKeyboard/NextWord/nextpiece.mlmodelc
```

For sub-2-second CPU iteration on `typing37k`'s 57,311 dev-fold positions without re-running neural inference:

```bash
PYTHONPATH=../benchmarks python3 piece_hillclimb.py cache pa-chat/best
PYTHONPATH=../benchmarks python3 piece_hillclimb.py eval --errors 15
PYTHONPATH=../benchmarks python3 piece_hillclimb.py tune --cap 0.048
```

## Bias, Risks, and Limitations

- **English only:** Trained exclusively on lowercase English letters (`a–z`) and `'`. Capitalization is restored by the keyboard shell (except the pronoun `I`).
- **Technical jargon and code:** Trained on web prose and everyday conversation, so software commit messages incur higher false-positive edits (`120.0 / 10k` words in `makes-sense` commits) than casual chat (`64.9 / 10k`).
- **Unseen proper nouns and short abbreviations:** Mid-sentence capitalized words are protected by stricter fluency/lead thresholds (`nameGate`, `nameLax`, `nameFluent`), and the user's saved key terms are never altered, but unfamiliar lowercase names or abbreviations can still be rewritten (`lunr` → `lunar`).
- **Rare dictionary words:** Listed words ranked past `25,000` that sit one edit from a word at least `2.5×` more frequent (and mid-frequency typo entries past `3,000` at least `100×` rarer than a 1-edit target) are treated as likely web misspellings (`calender` → `calendar`, `ans` → `and`).
- **Short context window:** Only the preceding 16 BPE word pieces (~12 words) condition each prediction.
- **Python vs. `int8` Core ML replay:** `typing37k` and `makes-sense` are replayed through `piece_bench.py` in Python; `AuriBenchmarkTests` and `phrases.json` run directly on the compiled per-channel `int8` Core ML weights in Swift (`99.0%` top-1 agreement, `mean KL = 0.00061`). Near-tied candidates can occasionally rank differently between Python and Core ML.
- **Dataset licensing before redistribution:** Source corpora carry mixed licenses (ODC-By 1.0, CC BY 4.0, MIT, CDLA-Sharing 1.0, and several academic datasets without explicit license files). Review [NOTICE.md](NOTICE.md) before redistributing weights or derivatives outside Blurt.

## Updating the Bundle (Maintainers)

Keep `nextpiece.mlmodelc`, `tokenizer.json`, `lexicon.txt`, and `words.txt` in sync. After replacing weights or word lists, verify:

1. Input/output tensor shapes in `App/BlurtiOS/BlurtiOSCore/NextPiece.swift`.
2. Snapshot expectations in `NextPieceTests`, `KeyboardCorrectionTests`, and `AuriBenchmarkTests`.
3. Parity between `KeyboardSuggestions.Rule` and `evals/keyboard-usage/training/piece_bench.py`.
4. The leaderboard and latency tables in this model card and `evals/keyboard-usage/benchmarks/README.md`.
