# Keyboard model training

These scripts produced the two weight files the keyboard ships in
`App/BlurtiOS/BlurtKeyboard/NextWord`: `nextword.safetensors` (suggestions) and
`edit.safetensors` (the autocorrect verifier). The notebooks one folder up
describe an earlier recipe and still prepare some of the inputs.

They are research scripts built on PyTorch and the Hugging Face libraries: each
model is a `transformers` model class, the training text is prepared as
`datasets` datasets, and both training loops run on `transformers.Trainer`.
Nothing here runs in CI: they need those libraries, a Swift toolchain, an Apple
Silicon Mac and several gigabytes of downloaded text. `evals/pyproject.toml`
leaves them out of the coverage gate for that reason. Ruff and mypy still check
them. Each script lists its dependencies in a PEP 723 header, so
`uv run SCRIPT` installs what it needs. NanoChat needs `transformers` 5.27 or later.

The rewrite was checked against the weights in the app: the shipped next-word
checkpoint loads into `NextWordModel` and scores the same, `nextword_data.py`
produces the same training messages as the original preparation, and exporting
the shipped verifier checkpoint through `edit_train.py` gives a byte-identical
`edit.safetensors`. A full retraining run with these scripts has not been
compared with the shipped weights.

## Working folder

Downloads, prepared arrays and checkpoints stay outside the repository, under
`$BLURT_KEYBOARD_WORK` (default `~/blurt-keyboard-training-work`). The scripts
expect these files there. `NextWord/NOTICE.md` gives each source and licence.

| Path                           | What it is                                                |
| ------------------------------ | --------------------------------------------------------- |
| `bst-validation.parquet`       | Blended Skill Talk validation split                       |
| `bst-test.parquet`             | Blended Skill Talk test split                             |
| `dl/bst-train.parquet`         | Blended Skill Talk training split                         |
| `dl/topical-train.json`        | Topical-Chat training conversations                       |
| `byu.json`                     | BYU Chit-Chat                                             |
| `persona.txt`                  | PersonaChat `train_none_original`                         |
| `tm.json`, `train.csv`         | Taskmaster-1 written dialogues and its training split ids |
| `soda.parquet`                 | SODA training split                                       |
| `en.zip`                       | NUS SMS Corpus, English release                           |
| `ite/`                         | ITE Typing dataset, unpacked                              |
| `notebook/more.npy`, `byu.npy` | Arrays `edit.ipynb` prepares                              |

The vocabulary is the shipped `NextWord/words.txt`. `next_word.ipynb` shows how
it was built.

## Next-word model

Run from this folder.

```bash
python3 nextword_data.py
```

That writes one dataset of whole messages per source to `data/`, and the two
held-out text files to `scratch/`. Then train the base model, and run a shorter
conversation pass from where it ends. Runs are saved under `runs/`.

```bash
python3 nextword_train.py base --mix "soda soda byu byu persona persona task sms topical bst bst" --steps 100000 --lr 0.002 --eval-steps 4000
```

```bash
python3 nextword_train.py chat --init base/last --mix "byu byu persona sms sms task topical bst bst bst" --steps 8000 --lr 0.0005 --eval-steps 400
```

Pack the best checkpoint of the second run and score the packed file on the
held-out text:

```bash
python3 nextword_pack.py chat/best
```

The result, `runs/chat/best/nextword.safetensors`, is the file the keyboard reads.

`nextword_model.py` holds the model, its tokenizer and the scoring.
`--nanochat 128x6` trains a `transformers` NanoChat model of that width and depth
on the same data instead, for comparison. The keyboard cannot read one.

## Edit verifier

The verifier reads the next-word model's word vectors and scores, so it is
trained after it and again whenever it changes. Put `nextword.safetensors` in
a model folder, here `m4`, inside the working folder.

`edit_train.py` compiles small Swift tools from `App/BlurtiOS/BlurtiOSCore`, so
the features it trains on are the ones the keyboard computes.

```bash
python3 edit_train.py "$BLURT_KEYBOARD_WORK/m4" prep
```

```bash
python3 edit_train.py "$BLURT_KEYBOARD_WORK/m4" train n1 '{"epochs":5,"ema":0.999,"lr":0.0003,"seed":1}'
```

```bash
python3 edit_train.py "$BLURT_KEYBOARD_WORK/m4" export n1 0.96 0.95
```

The export keeps 96% of recorded misspelling fixes at the low cutoff and 95% of
correctly typed known words at the high one. It maps both onto the thresholds
in `EditVerifier.swift`, writes `m4/edit.safetensors` and compares the Swift
scores with PyTorch's. Checkpoints are saved with `save_pretrained` under
`m4/edit/`. `EditVerifier.distantThreshold` is in those mapped
units, so set it again after an export with different cutoffs.

## Engine replay

The offline scores above do not include the spell checker or the engine's own
rules. The replay types recorded phone events and clean held-out text through
`KeyboardSuggestions` in the iPhone test host.

```bash
python3 replay_make.py m4
```

```bash
BUILD=1 ./replay.sh m4 run1 phonedev cleandev
```

```bash
cd "$BLURT_KEYBOARD_WORK" && python3 "$OLDPWD/replay_score.py" run1 phonedev cleandev
```

`replay_make.py` writes `big.json`: up to 1,200 events per group from the
development and test folds, and 1,500 clean chat lines with the typing study's
prompts. Tune on `phonedev` and `cleandev`. Report `phonetest` and `cleantest`.
