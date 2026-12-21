"""Build big.json for the engine replay: clean held-out text and recorded phone typing events.

Usage: replay_make.py MODELDIR, after `edit_train.py MODELDIR prep`.
"""

import csv
import hashlib
import json
import random
import re
import sys

import numpy as np

from nextword_model import WORK as W

R = W / "scratch"

MODEL = W / sys.argv[1]
random.seed(7)
out = {}


def tokenize(s):
    return re.findall(
        "[a-z]+(?:'[a-z]+)?",
        re.sub(r"\S*(?:@|https?:|www\.|\d)\S*|<[^>]*>", " ", s.lower().replace("’", "'")),
    )


def split(key):
    p = int.from_bytes(hashlib.sha256(key.encode()).digest()[:4], "big") % 100
    return "train" if p < 60 else "dev" if p < 80 else "test"


ite: dict[str, set[str]] = {"dev": set(), "test": set()}
for r in csv.DictReader((W / "ite/processed2020/english/sentences.csv").open()):
    s = split("prompt/" + r["SENTENCE_ID"])
    t = " ".join(tokenize(r["SENTENCE"]))
    if s in ite and len(t.split()) >= 2:
        ite[s].add(t)
for name, src in (("dev", "validation"), ("test", "test")):
    lines = sorted(set((R / (src + ".txt")).read_text().splitlines()))
    random.shuffle(lines)
    rows = [{"group": "chat", "keys": line, "target": line} for line in lines[:1500]]
    rows += [{"group": "prompt", "keys": line, "target": line} for line in sorted(ite[name])]
    out["clean" + name] = rows
    z = np.load(MODEL / "edit" / f"{name}.npz")
    seen: set[tuple[str, str]] = set()
    count: dict[str, int] = {}
    rows = []
    order = list(enumerate((MODEL / "edit" / f"{name}.tsv").read_text().split("\n")[:-1]))
    random.shuffle(order)
    for i, line in order:
        kind = str(z["source"][i])
        if kind not in ("phone", "typo", "rare"):
            continue
        ctx, typed, prop, _ = line.split("\t")
        if (ctx, typed) in seen:
            continue
        want = prop if z["label"][i] > 0.5 else typed
        group = kind + ("-fix" if z["label"][i] > 0.5 else "-keep")
        if count.get(group, 0) >= 1200:
            continue
        seen.add((ctx, typed))
        count[group] = count.get(group, 0) + 1
        rows.append(
            {
                "group": group,
                "keys": ctx + typed,
                "target": ctx + want,
                "typed": typed,
                "want": want,
            }
        )
    out["phone" + name] = rows
    print(name, len(out["clean" + name]), count)
(W / "big.json").write_text(json.dumps(out))
