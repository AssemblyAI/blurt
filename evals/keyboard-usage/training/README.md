# Keyboard model training

These scripts produced what the keyboard ships in `App/BlurtiOS/BlurtKeyboard/NextWord`:
`nextpiece.mlmodelc` (the model), `tokenizer.json` (its word pieces) and `lexicon.txt`
(the real words Space corrects towards). One model does completion, next-word
prediction and correction. It reads 16 word pieces of context and up to 16 letters typed
of the word in progress, and a beam search spells out whole words.

They are research scripts built on PyTorch and the Hugging Face libraries: the
model is a `transformers` model class, the training text is prepared as
`datasets` datasets, and the training loop runs on `transformers.Trainer`.
Nothing here runs in CI: they need those libraries and several gigabytes of downloaded text.
`evals/pyproject.toml` leaves them out of the coverage gate for that reason. Ruff and mypy still
check them.

On 66,627 held-out word positions the shipped weights (`pa-chat/best` below) put the right
word first 24.9% of the time with nothing typed, 64.3% with two letters typed, and 91.8%
when the whole word is typed with an error. The word model they replace, which could not
read letters, scored 26.4% with nothing typed.

## Working folder

Downloads, prepared arrays and checkpoints stay outside the repository, under
`$BLURT_KEYBOARD_WORK` (default `~/blurt-keyboard-training-work`). The scripts
expect these files there. `NextWord/NOTICE.md` gives each source and licence.

| Path                                      | What it is                                                       |
| ----------------------------------------- | ---------------------------------------------------------------- |
| `bst-validation.parquet`                  | Blended Skill Talk validation split                              |
| `bst-test.parquet`                        | Blended Skill Talk test split                                    |
| `dl/bst-train.parquet`                    | Blended Skill Talk training split                                |
| `dl/topical-train.json`                   | Topical-Chat training conversations                              |
| `dl/msc.parquet`                          | Multi-Session Chat, from `nayohan/multi_session_chat` on the Hub |
| `byu.json`                                | BYU Chit-Chat                                                    |
| `persona.txt`                             | PersonaChat `train_none_original`                                |
| `tm.json`, `train.csv`                    | Taskmaster-1 written dialogues and its training split ids        |
| `soda.parquet`                            | SODA training split                                              |
| `soda-valid.parquet`, `soda-test.parquet` | SODA's other two splits, also trained on                         |
| `en.zip`                                  | NUS SMS Corpus, English release                                  |
| `ite/`                                    | ITE Typing dataset, unpacked; its prompts are held out           |

The vocabulary is the shipped `NextWord/words.txt`, carried over from the
previous model. The educational-web source is read from the Hub and needs no
file here.

## The model

Run from this folder.

```bash
python3 nextword_data.py
```

```bash
python3 piece_data.py
```

```bash
PYTHONPATH=../benchmarks python3 piece_noise.py
```

The first writes one dataset of whole messages per source to `data/` and the held-out text
to `scratch/`. The second learns 8,192 word pieces from that text (`pieces/tokenizer.json`)
and encodes every source with them.

Training is three stages, each starting from the last one's weights: general
English from the web, then SODA's written dialogue, then conversation people
typed. `--typed` is the share of words shown with letters. `--noise` draws their errors from
`noise.json`, which `piece_noise.py` counts from the training fold of the typing study: the
misspellings people made of a word, or a slip at the rates people made each kind.
Runs are saved under `runs/`.

```bash
python3 piece_train.py pa-web --mix "web" --steps 100000 --lr 0.002 --eval-steps 10000 --typed 0.5 --noise noise.json
```

```bash
python3 piece_train.py pa-soda --init pa-web/last --mix "soda" --steps 30000 --lr 0.002 --eval-steps 5000 --typed 0.5 --noise noise.json
```

```bash
python3 piece_train.py pa-chat --init pa-soda/last --mix "byu byu persona sms sms task topical bst bst bst msc msc web800k" --steps 20000 --lr 0.0005 --eval-steps 1000 --typed 0.5 --noise noise.json
```

`--layers` and `--width` on the first stage train another size (the default is 4 and 256).
Convert the best checkpoint to a compiled Core ML model with 6-bit weights. It needs
Xcode's command-line tools.

```bash
python3 piece_export.py pa-chat/best
```

Count the words of the training text and keep those seen at least 20 times on the web,
commonest first, beside the 16,384 of `words.txt`:

```bash
python3 piece_lexicon.py
```

`piece_bench.py --lexicon 20` reads the resulting `lexicon.tsv`; the keyboard's
`lexicon.txt` is the same list, one word a line.

`piece_model.py` holds the model, the beam search and the held-out scoring.
`nextword_model.py` and `nextword_train.py` hold the transformer blocks and the Trainer
settings it builds on, and still train the earlier word-level model.

## The correction rule

`piece_bench.py` is the keyboard's Space rule in Python, so a benchmark of thousands of
messages runs in minutes on a GPU instead of in the simulator. The flags below are the
values in `KeyboardSuggestions.Rule`. Change one side and change the other: on the 72
phrases of `../phrases.json` the two produce the same text at every Space.

```bash
python3 piece_bench.py pa-chat/best ship --lexicon 20 --margin 7 --sure -1 --mark -2 --far 2 --fixed --look 4 --split 4.5 --fluent -5 --show 0 --channel 1 --mix 0.5 --gate 3 --stranger 0.5 --sigma 0.5 --twin 0.05 --vowel 0.02 --near 1 --ranked --cap --lax -2 --longer 8 --doubt 5 --rare 25000 --back 1.5 --short 2.5
```

[`../benchmarks`](../benchmarks/README.md) builds the replay file and scores the logs.
`piece_tune.py` scores a run on the development fold of `typing37k`; the numbers above
were chosen there, not on the test fold. Both need `PYTHONPATH=../benchmarks`.

For fast rule and channel iteration without re-running the model, `piece_hillclimb.py`
caches the model's candidate log-probabilities once on `typing37k`'s dev fold (`cache`),
then re-scores all ~57k dev word positions on CPU in under two seconds (`eval`) or runs
coordinate-ascent hillclimbing (`tune`) with a false-positive cap:

```bash
PYTHONPATH=../benchmarks python3 piece_hillclimb.py cache pa-chat/best
PYTHONPATH=../benchmarks python3 piece_hillclimb.py eval --errors 15
PYTHONPATH=../benchmarks python3 piece_hillclimb.py tune --cap 0.048
```

## Training on a rented GPU

`runpod_train.py` runs the same recipe on a [RunPod](https://www.runpod.io) pod. It needs
`runpodctl` signed in to your account and the SSH key `~/.ssh/id_ed25519`. Prepare the datasets
here first; the script copies them up, so the pod needs none of the source downloads.

```bash
python3 runpod_train.py up
```

```bash
python3 runpod_train.py wait POD
```

```bash
python3 runpod_train.py deploy HOST PORT web soda byu persona sms task topical bst msc
```

```bash
python3 runpod_train.py run HOST PORT web -- web --mix "web" --steps 100000 --lr 0.002 --eval-steps 10000
```

```bash
python3 runpod_train.py logs HOST PORT web
```

```bash
python3 runpod_train.py pull HOST PORT web
```

```bash
python3 runpod_train.py down POD
```

`up` prints the pod's id and `wait` its address. `run` starts `nextword_train.py` in a tmux
session with the arguments after `--`, so it survives a dropped connection; run the stages one
after another, each starting from the one before. A pod bills until `down` deletes it, and its
disk goes with it, so `pull` the runs first.
