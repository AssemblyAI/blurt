# Blurt keyboard English model

The model behind the Blurt iPhone keyboard's suggestion bar and autocorrect. It runs on the
phone's CPU, needs no network and no Full Access, and keeps nothing the user types.

| File                 | Size   | What it is                                                              |
| -------------------- | ------ | ----------------------------------------------------------------------- |
| `nextpiece.mlmodelc` | 3.1 MB | The compiled Core ML model, weights stored at 6 bits                    |
| `tokenizer.json`     | 0.6 MB | Its 8,192 word pieces (byte-pair encoding, a `</w>` suffix ends a word) |
| `lexicon.txt`        | 0.9 MB | 103,227 real words, commonest first, that Space may correct towards     |
| `words.txt`          | 0.1 MB | 16,384 common words; a missed Space is only ever restored between these |
| `NOTICE.md`          |        | [Training sources and their licences](NOTICE.md)                        |

## What it does

One model answers three questions.

- **What word comes next?** After a space, the bar offers up to three words.
- **What word is this going to be?** Within a word, the model also reads the letters typed
  so far and completes them.
- **Did the user mean another word?** At Space, the typed word, the model's other
  readings of the same letters, the real words one slip away, and the same letters split
  into two or three words compete. Each is scored by the model and by how likely a thumb
  aiming for it would type these letters. Once the next word is typed, the word before it
  is read again. [The design guide](../../DESIGN.md#keys) lists the rule.

## Architecture

A causal Transformer with four layers, 256 wide, eight attention heads: 3,938,688
parameters.

| Input     | Shape         | Meaning                                                                      |
| --------- | ------------- | ---------------------------------------------------------------------------- |
| `ids`     | `[1, 16]`     | The last 16 word pieces before the cursor. Piece 1 opens a message           |
| `letters` | `[1, 16, 16]` | For each position, up to 16 letters typed of the word it predicts (a–z, `'`) |
| `last`    | `[1]`         | The position to read the answer from                                         |

The output `scores` is `[1, 8192]`: the natural-log probability of every next piece.
`NextPiece.swift` runs a beam search over it (5 beams, 4 pieces deep) to spell whole words.

## Training

New weights, three stages, each starting from the last. In half the training words the
model sees letters, and three in ten of those carry an error, so it learns that `doign`
points at `doing`. The errors are the ones people made: `piece_noise.py` counts them from
the training fold of the typing study the benchmark below also uses. No Blurt typing history, messages or dictation audio enter
training; [NOTICE.md](NOTICE.md) lists every source.

| Stage | Text                                                                                                                                                              | Steps   | Learning rate |
| ----- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------- | ------------- |
| Web   | One million pages of educational web text (SmolLM-Corpus)                                                                                                         | 100,000 | 0.002         |
| SODA  | Written dialogue                                                                                                                                                  | 30,000  | 0.002         |
| Chat  | Typed conversation: BYU Chit-Chat, PersonaChat, NUS SMS, Taskmaster, Topical-Chat, Blended Skill Talk, Multi-Session Chat, and 800,000 of the web sentences again | 20,000  | 0.0005        |

Batches of 256 windows, a cosine schedule, and the checkpoint kept is the one that scores
best on held-out conversation. The whole recipe takes about 75 minutes on one RTX 4090.

### Reproduce it

The scripts are in [`evals/keyboard-usage/training`](../../../../evals/keyboard-usage/training/README.md),
on PyTorch and the Hugging Face libraries. That README lists the source files to download
into the working folder first. Then, from that folder:

```bash
python3 nextword_data.py
```

```bash
python3 piece_data.py
```

```bash
PYTHONPATH=../benchmarks python3 piece_noise.py
```

```bash
python3 piece_train.py pa-web --mix "web" --steps 100000 --lr 0.002 --eval-steps 10000 --typed 0.5 --noise noise.json
```

```bash
python3 piece_train.py pa-soda --init pa-web/last --mix "soda" --steps 30000 --lr 0.002 --eval-steps 5000 --typed 0.5 --noise noise.json
```

```bash
python3 piece_train.py pa-chat --init pa-soda/last --mix "byu byu persona sms sms task topical bst bst bst msc msc web800k" --steps 20000 --lr 0.0005 --eval-steps 1000 --typed 0.5 --noise noise.json
```

```bash
python3 piece_export.py pa-chat/best
```

```bash
python3 piece_lexicon.py
```

The first two prepare the text and learn the word pieces; the third counts the typing
errors. The three training commands
are the stages above. `piece_export.py` writes `runs/pa-chat/best/nextpiece.mlmodelc`, and
`piece_lexicon.py` counts the words that become `lexicon.txt`. `runpod_train.py` in the
same folder rents a GPU and runs the same commands there.

### Score it

```bash
python3 piece_bench.py pa-chat/best ship --lexicon 20 --margin 7 --sure -1 --mark -2 --far 2 --fixed --look 4 --split 4.5 --fluent -5 --show 0.5 --channel 1 --mix 0.5 --gate 3 --stranger 0.5 --sigma 0.5 --twin 0.05 --near 1 --ranked --cap --lax -2 --longer 8 --back 1.5 --short 2.5
```

```bash
python3 ../benchmarks/public_benchmarks.py score ship
```

`piece_bench.py` types each benchmark message through the keyboard's Space rule in Python;
its flags are the numbers in `KeyboardSuggestions.Rule`.

## Evaluation

Measured on 22 December 2026. [The benchmark notes](../../../../evals/keyboard-usage/benchmarks/README.md)
say how each set is run and scored.

### Where it ranks

Against the other systems each public benchmark scores. The tables below give every system's figures and its parameter count, so accuracy
can be set against size.

Parameters are each system's trained weights, from its own model card or the benchmark's
card. "None" is a dictionary or word-count method with no trained network. Blurt's 3,938,688
are stored at 6 bits each.

| Benchmark                     | Measure                            | Blurt  | Rank     | Ahead of it                                   |
| ----------------------------- | ---------------------------------- | ------ | -------- | --------------------------------------------- |
| typing37k                     | Typos fixed                        | 59.34% | 2nd of 7 | Keylime m2                                    |
| typing37k                     | Correct words changed (lower wins) | 0.053% | 1st of 7 |                                               |
| makes-sense fix, chat         | Keystrokes saved per 100 words     | +6.8   | 3rd of 4 | The 5B teacher, the 36 KB model               |
| makes-sense fix, commits      | Keystrokes saved per 100 words     | +6.0   | 3rd of 4 | The 5B teacher, the 36 KB model               |
| makes-sense fix, real typos   | Keystrokes saved per 100 words     | +2.8   | 3rd of 4 | The 36 KB model, the 5B teacher               |
| makes-sense complete, chat    | Keystrokes saved per prompt        | +0.268 | 2nd of 4 | The 5B teacher                                |
| makes-sense complete, commits | Keystrokes saved per prompt        | +0.023 | 3rd of 4 | The 5B teacher, the 36 KB model               |
| Auri iPhone keyboard, typing  | Points of 75                       | 43.6   | 6th of 7 | Apple, Auri 4.0, Gboard, SwiftKey, Auri 3.8.0 |

It beats T5-large-spell, Apple's spell checker, SymSpell, JamSpell and Hunspell on typos
fixed while changing fewer correct words than any of them, and macOS's built-in autocorrect
and completion on every makes-sense column. Keylime m2, the one system ahead on typos
fixed, has 27 times the parameters and changes eight times as many correct words.

### Prediction

66,627 word positions from held-out conversation, none seen in training.

| What is typed of the word | Right word first | Right word in the top three |
| ------------------------- | ---------------- | --------------------------- |
| Nothing                   | 24.9%            | 39.7%                       |
| Its first two letters     | 64.3%            | 82.5%                       |
| All of it, with an error  | 91.8%            | 97.4%                       |

### Autocorrect: typing37k

[`MostLime/typing37k-clean`](https://huggingface.co/datasets/MostLime/typing37k-clean):
phone-typed messages with autocorrect off. Each system sees only the words typed so far.
Blurt is scored on the held-out fifth of the set (4,429 of 7,464 typos fixed; 146 of 274,333
correct words changed); the others are the benchmark's published figures.

| System              | Parameters    | Size     | Typos fixed | Correct words changed |
| ------------------- | ------------- | -------- | ----------- | --------------------- |
| Keylime m2          | 106M          | 80 MB    | 68.68%      | 0.441%                |
| **Blurt**           | **3.9M**      | **3 MB** | **59.34%**  | **0.053%**            |
| T5-large-spell      | 738M          |          | 54.82%      | 5.42%                 |
| SymSpell, by word   | none          |          | 46.60%      | 1.616%                |
| Apple spell checker | not published |          | 46.55%      | 0.138%                |
| JamSpell            | none          |          | 45.16%      | 0.174%                |
| Hunspell            | none          |          | 37.48%      | 1.093%                |

### Autocorrect: makes-sense fix

[`makes-sense/keyboard-eval`](https://huggingface.co/datasets/makes-sense/keyboard-eval):
the word just ended by Space is repaired or left alone. Keystrokes saved per 100 words,
then the share of typos repaired and correct words spoiled per 10,000.

| System                   | Parameters    | Chat (2,997)            | Commits (1,500)         | Real typos (2,136)      |
| ------------------------ | ------------- | ----------------------- | ----------------------- | ----------------------- |
| makes-sense teacher (5B) | 5B            | +10.4 · 86.1% · 6.5     | +7.4 · 76.5% · 53.3     | +3.7 · 50.0% · 76.6     |
| makes-sense 36 KB        | 35,856        | +6.9 · 57.8% · 13.0     | +7.0 · 51.9% · 13.3     | +3.9 · 18.4% · 0.0      |
| **Blurt**                | **3.9M**      | **+6.8 · 78.4% · 39.0** | **+6.0 · 62.7% · 53.3** | **+2.8 · 39.6% · 95.8** |
| macOS built-in           | not published | +1.9 · 60.0% · 84.4     | −7.9 · 53.7% · 200.0    | −5.6 · 46.7% · 172.4    |

### Completion: makes-sense complete

A line cut mid-message. Keystrokes saved per prompt, then how often a suggestion was
shown and how often a shown one was right. A wrong suggestion costs two keystrokes.

| System                   | Parameters    | Chat (2,996)               | Commits (1,500)            |
| ------------------------ | ------------- | -------------------------- | -------------------------- |
| makes-sense teacher (5B) | 5B            | +0.444 · 28.9% · 79.5%     | +0.154 · 18.5% · 76.9%     |
| makes-sense 36 KB        | 35,856        | +0.243 · 28.5% · 75.6%     | +0.145 · 20.6% · 72.8%     |
| **Blurt**                | **3.9M**      | **+0.268 · 42.2% · 87.1%** | **+0.023 · 23.8% · 79.3%** |
| macOS built-in           | not published | +0.039 · 72.9% · 62.3%     | −0.494 · 71.0% · 43.3%     |

### Typing: Auri iPhone keyboard benchmark

[Auri's 2026 benchmark](https://auri.ai/research/iphone-keyboard-benchmark-2026/) types 90 fixed
cases on one iPhone 15 Pro: 50 single words to correct or leave alone (35 misspellings, 15
correct), 20 words to complete from a prefix, and 20 next words to predict. A completion or a
next word counts when it is among the three shown. Its
[cases and per-case results](https://github.com/Feanor-Labs/auri-keyboard-benchmark-2026/tree/2026-08-28)
are public (CC BY 4.0). Auri, which makes two of the keyboards, ran it. The other rows are
its published figures. Blurt's row is the same 90 cases typed through the keyboard's own
code in the iOS simulator on 22 December 2026, not tapped on a phone by Auri's runner.

| Keyboard   | Auto-correction | Completion | Next word | Typing, of 75 |
| ---------- | --------------- | ---------- | --------- | ------------- |
| Apple      | 50/50           | 18/20      | 16/20     | 70.0          |
| Auri 4.0   | 45/50           | 15/20      | 20/20     | 66.0          |
| Gboard     | 43/50           | 17/20      | 18/20     | 64.9          |
| SwiftKey   | 40/50           | 17/20      | 16/20     | 61.0          |
| Auri 3.8.0 | 49/50           | 6/20       | 0/20      | 45.2          |
| **Blurt**  | **31/50**       | **15/20**  | **5/20**  | **43.6**      |
| Wispr Flow | 49/50           | none       | none      | 39.2          |

Blurt is sixth of seven. None of these keyboards publishes a parameter count. The benchmark
also scores swipe typing (25 more points), which Blurt's keyboard does not have, and voice
typing from ten played clips, which was not run for Blurt.

- **Auto-correction.** All 15 correct words were left alone and 16 of 35 misspellings were
  fixed. The 19 misses are common misspellings such as `becuase`, `recieve` and
  `definately`. Fourteen of them are on the keyboard's list of real words, which is counted
  from web text where people misspell them often enough to be listed, so the rule protects
  them.
- **Next word.** After 15 of the 20 phrases the bar showed nothing. It offers a next word
  only when the model is at least half sure, a setting chosen on the makes-sense completion
  score, where a wrong suggestion costs keystrokes. This benchmark does not penalize a wrong
  suggestion.

## Limits

- **English only**, lowercase letters and the apostrophe. It never proposes a capital
  except for the pronoun `I`; the keyboard restores the typed word's case.
- **Technical words.** It was trained on web text and conversation, so on commit messages
  it changes more correct words (53 per 10,000) than on chat (39).
- **Words on no list.** It repairs 40% of real-world misspellings, fewer than the system
  spell checker (47%), and it can change a name it has never seen: `lunr` to `lunar`. The
  app's own key terms are never changed.
- **Context is 16 word pieces**, about a dozen words.
- **The scores above come from a Python replay** of the keyboard's rule with unrounded
  weights. The Swift rule gives the same text on the 72 phrases of
  `evals/keyboard-usage/phrases.json`, but the 6-bit weights in the app can order two
  nearly tied words differently.
- **Speed and memory on a phone are not yet measured.** In the simulator one model call
  takes about 2.5 ms and a key about 30 ms, 10 ms of it the candidates the rule weighs.

## Updating it

Keep the four files together. After replacing the model, check the input and output shapes
in `NextPiece.swift`, the expected suggestions in `NextPieceTests`, the numbers in
`KeyboardSuggestions.Rule` against `piece_bench.py`, and the tables above.
