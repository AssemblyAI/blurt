# Keyboard model training

These scripts produced the weight file the keyboard ships in
`App/BlurtiOS/BlurtKeyboard/NextWord`: `nextword.mlmodelc` (suggestions).
Autocorrect has no model of its own: Space accepts the spell checker's fix for a
word it flags.

They are research scripts built on PyTorch and the Hugging Face libraries: each
model is a `transformers` model class, the training text is prepared as
`datasets` datasets, and the training loop runs on `transformers.Trainer`.
Nothing here runs in CI: they need those libraries, an Apple
Silicon Mac and several gigabytes of downloaded text. `evals/pyproject.toml`
leaves them out of the coverage gate for that reason. Ruff and mypy still check
them. Each script lists its dependencies in a PEP 723 header, so
`uv run SCRIPT` installs what it needs.

The rewrite was checked against the weights in the app: the shipped next-word
checkpoint loads into `NextWordModel` and scores the same, and `nextword_data.py`
produces the same training messages as the original preparation. The weights in the app are the best checkpoint of the
recipe below, run with these scripts. On the 5,437 held-out test lines it scores 41.80% top-3 and
26.37% top-1, against 40.85% and 25.57% for the weights trained before these scripts.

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

## Next-word model

Run from this folder.

```bash
python3 nextword_data.py
```

That writes one dataset of whole messages per source to `data/`, and the two
held-out text files to `scratch/`. `python3 nextword_data.py web` prepares one
source on its own.

Training is three stages, each starting from the last one's weights: general
English from the web, then SODA's written dialogue, then conversation people
typed. Runs are saved under `runs/`.

```bash
python3 nextword_train.py web --mix "web" --steps 100000 --lr 0.002 --eval-steps 10000
```

```bash
python3 nextword_train.py soda --init web/last --mix "soda" --steps 30000 --lr 0.002 --eval-steps 5000
```

```bash
python3 nextword_train.py chat --init soda/last --mix "byu byu persona sms sms task topical bst bst bst msc msc" --steps 20000 --lr 0.0005 --eval-steps 1000
```

Convert the best checkpoint of the last run to a compiled Core ML model, with
its weights stored as 6-bit lookups, and score that model on the held-out text:

```bash
python3 coreml_export.py chat/best
```

The result, the folder `runs/chat/best/nextword.mlmodelc`, is what the keyboard
loads. It needs Xcode's command-line tools.

`nextword_model.py` holds the model, its tokenizer and the scoring.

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

## Engine replay

The offline scores above do not include the spell checker or the engine's own
rules. The replay types benchmark text through `KeyboardSuggestions` in the
iPhone test host. [`../benchmarks`](../benchmarks/README.md) builds the replay
file and scores the logs.

```bash
BUILD=1 REPLAY_FILE="$BLURT_KEYBOARD_WORK/public.json" ./replay.sh m4 run1 t37k msfix mscomplete
```
