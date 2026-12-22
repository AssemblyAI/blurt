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
  readings of the same letters, and the same letters split into two or three words
  compete on the model's score. [The design guide](../../DESIGN.md#keys) lists the rule.

## Architecture

A causal Transformer with four layers, 256 wide, eight attention heads.

| Input     | Shape         | Meaning                                                                      |
| --------- | ------------- | ---------------------------------------------------------------------------- |
| `ids`     | `[1, 16]`     | The last 16 word pieces before the cursor. Piece 1 opens a message           |
| `letters` | `[1, 16, 16]` | For each position, up to 16 letters typed of the word it predicts (a–z, `'`) |
| `last`    | `[1]`         | The position to read the answer from                                         |

The output `scores` is `[1, 8192]`: the natural-log probability of every next piece.
`NextPiece.swift` runs a beam search over it (5 beams, 4 pieces deep) to spell whole words.

## Training

New weights, three stages, each starting from the last. In half the training words the
model sees letters, and in half of those the letters carry a generated slip, so it learns
that `doign` points at `doing`. No Blurt typing history, messages or dictation audio enter
training; [NOTICE.md](NOTICE.md) lists every source.

| Stage | Text                                                                                                                      | Steps   | Learning rate |
| ----- | ------------------------------------------------------------------------------------------------------------------------- | ------- | ------------- |
| Web   | One million pages of educational web text (SmolLM-Corpus)                                                                 | 100,000 | 0.002         |
| SODA  | Written dialogue                                                                                                          | 30,000  | 0.002         |
| Chat  | Typed conversation: BYU Chit-Chat, PersonaChat, NUS SMS, Taskmaster, Topical-Chat, Blended Skill Talk, Multi-Session Chat | 20,000  | 0.0005        |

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
python3 piece_train.py pa-web --mix "web" --steps 100000 --lr 0.002 --eval-steps 10000 --typed 0.5
```

```bash
python3 piece_train.py pa-soda --init pa-web/last --mix "soda" --steps 30000 --lr 0.002 --eval-steps 5000 --typed 0.5
```

```bash
python3 piece_train.py pa-chat --init pa-soda/last --mix "byu byu persona sms sms task topical bst bst bst msc msc" --steps 20000 --lr 0.0005 --eval-steps 1000 --typed 0.5
```

```bash
python3 piece_export.py pa-chat/best
```

```bash
python3 piece_lexicon.py
```

The first two prepare the text and learn the word pieces. The three training commands
are the stages above. `piece_export.py` writes `runs/pa-chat/best/nextpiece.mlmodelc`, and
`piece_lexicon.py` counts the words that become `lexicon.txt`. `runpod_train.py` in the
same folder rents a GPU and runs the same commands there.

### Score it

```bash
python3 piece_bench.py pa-chat/best ship --lexicon 20 --margin 7 --sure -1 --mark -2 --far 2 --fixed --look 4 --split 4.5 --fluent -5 --show 0.5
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

Against the other systems each public benchmark scores, leaving out the earlier Blurt
keyboard. The tables below give every system's figures.

| Benchmark                     | Measure                            | Blurt  | Rank           | Ahead of it                     |
| ----------------------------- | ---------------------------------- | ------ | -------------- | ------------------------------- |
| typing37k                     | Typos fixed                        | 48.98% | 3rd of 7       | Keylime m2, T5-large-spell      |
| typing37k                     | Correct words changed (lower wins) | 0.146% | 2nd of 7       | Apple spell checker             |
| makes-sense fix, chat         | Keystrokes saved per 100 words     | +6.7   | 3rd of 4       | The 5B teacher, the 36 KB model |
| makes-sense fix, commits      | Keystrokes saved per 100 words     | +2.4   | 3rd of 4       | The 5B teacher, the 36 KB model |
| makes-sense fix, real typos   | Keystrokes saved per 100 words     | +3.7   | Joint 2nd of 4 | The 36 KB model                 |
| makes-sense complete, chat    | Keystrokes saved per prompt        | +0.225 | 3rd of 4       | The 5B teacher, the 36 KB model |
| makes-sense complete, commits | Keystrokes saved per prompt        | −0.051 | 3rd of 4       | The 5B teacher, the 36 KB model |

It beats Apple's spell checker, SymSpell, JamSpell and Hunspell on typos fixed, and macOS's
built-in autocorrect and completion on every makes-sense column. Keylime m2, the one
system well ahead on typos fixed, is about 25 times its size and changes three times as
many correct words.

### Prediction

66,627 word positions from held-out conversation, none seen in training.

| What is typed of the word | Right word first | Right word in the top three |
| ------------------------- | ---------------- | --------------------------- |
| Nothing                   | 25.5%            | 40.5%                       |
| Its first two letters     | 65.7%            | 83.9%                       |
| All of it, with one slip  | 94.4%            | 98.5%                       |

The word-level model this replaced could not read letters. With nothing typed it scored
26.4% and 41.8% on its own held-out lines.

### Autocorrect: typing37k

[`MostLime/typing37k-clean`](https://huggingface.co/datasets/MostLime/typing37k-clean):
phone-typed messages with autocorrect off. Each system sees only the words typed so far.
Blurt is scored on the held-out fifth of the set (3,656 of 7,464 typos fixed; 400 of 274,333
correct words changed); the others are the benchmark's published figures.

| System                  | Size     | Typos fixed | Correct words changed |
| ----------------------- | -------- | ----------- | --------------------- |
| Keylime m2              | 80 MB    | 68.68%      | 0.441%                |
| T5-large-spell          |          | 54.82%      | 5.42%                 |
| **Blurt**               | **3 MB** | **48.98%**  | **0.146%**            |
| SymSpell, by word       |          | 46.60%      | 1.616%                |
| Apple spell checker     |          | 46.55%      | 0.138%                |
| Blurt before this model |          | 45.71%      | 0.088%                |
| JamSpell                |          | 45.16%      | 0.174%                |
| Hunspell                |          | 37.48%      | 1.093%                |

### Autocorrect: makes-sense fix

[`makes-sense/keyboard-eval`](https://huggingface.co/datasets/makes-sense/keyboard-eval):
the word just ended by Space is repaired or left alone. Keystrokes saved per 100 words,
then the share of typos repaired and correct words spoiled per 10,000.

| System                   | Chat (2,997)            | Commits (1,500)         | Real typos (2,136)      |
| ------------------------ | ----------------------- | ----------------------- | ----------------------- |
| makes-sense teacher (5B) | +10.4 · 86.1% · 6.5     | +7.4 · 76.5% · 53.3     | +3.7 · 50.0% · 76.6     |
| makes-sense 36 KB        | +6.9 · 57.8% · 13.0     | +7.0 · 51.9% · 13.3     | +3.9 · 18.4% · 0.0      |
| **Blurt**                | **+6.7 · 73.6% · 39.0** | **+2.4 · 51.7% · 93.3** | **+3.7 · 35.2% · 57.5** |
| Blurt before this model  | +3.1 · 61.7% · 64.9     | +2.1 · 52.7% · 93.3     | +5.6 · 39.3% · 57.5     |
| macOS built-in           | +1.9 · 60.0% · 84.4     | −7.9 · 53.7% · 200.0    | −5.6 · 46.7% · 172.4    |

### Completion: makes-sense complete

A line cut mid-message. Keystrokes saved per prompt, then how often a suggestion was
shown and how often a shown one was right. A wrong suggestion costs two keystrokes.

| System                   | Chat (2,996)               | Commits (1,500)            |
| ------------------------ | -------------------------- | -------------------------- |
| makes-sense teacher (5B) | +0.444 · 28.9% · 79.5%     | +0.154 · 18.5% · 76.9%     |
| makes-sense 36 KB        | +0.243 · 28.5% · 75.6%     | +0.145 · 20.6% · 72.8%     |
| **Blurt**                | **+0.225 · 42.3% · 84.4%** | **−0.051 · 21.9% · 67.8%** |
| macOS built-in           | +0.039 · 72.9% · 62.3%     | −0.494 · 71.0% · 43.3%     |
| Blurt before this model  | −0.284 · 96.1% · 52.5%     | −0.804 · 90.8% · 37.7%     |

## Limits

- **English only**, lowercase letters and the apostrophe. It never proposes a capital
  except for the pronoun `I`; the keyboard restores the typed word's case.
- **Technical words.** It was trained on web text and conversation, so on commit messages
  it changes more correct words (93 per 10,000) than on chat (39).
- **Rare words.** It fixes fewer real-world misspellings of uncommon words than the system
  spell checker did (+3.7 against +5.6 above).
- **Context is 16 word pieces**, about a dozen words.
- **The scores above come from a Python replay** of the keyboard's rule with unrounded
  weights. The Swift rule gives the same text on the 72 phrases of
  `evals/keyboard-usage/phrases.json`, but the 6-bit weights in the app can order two
  nearly tied words differently.
- **Speed and memory on a phone are not yet measured.** In the simulator one model call
  takes about 2.5 ms.

## Updating it

Keep the four files together. After replacing the model, check the input and output shapes
in `NextPiece.swift`, the expected suggestions in `NextPieceTests`, the numbers in
`KeyboardSuggestions.Rule` against `piece_bench.py`, and the tables above.
