# /// script
# requires-python = ">=3.11"
# dependencies = ["accelerate", "datasets", "numpy", "torch", "transformers>=5.27"]
# ///
"""Edit verifier data, training with `transformers.Trainer`, export and scoring.

Usage: edit_train.py MODELDIR prep | train TAG [JSON] | export TAG RECALL KEEP
"""

import csv
import hashlib
import json
import math
import os
import random
import re
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict
from functools import lru_cache
from pathlib import Path

import numpy as np
import torch
from datasets import Dataset
from torch import nn
from torch.optim.lr_scheduler import LambdaLR
from transformers import PretrainedConfig, PreTrainedModel, Trainer, TrainingArguments
from transformers.modeling_outputs import SequenceClassifierOutput

from nextword_pack import quantize, unpack

repo = Path(__file__).resolve().parents[3]
# Downloads and checkpoints live outside the repository. `notebook` holds the
# arrays edit.ipynb prepares (more.npy, byu.npy).
ROOT = Path(os.environ.get("BLURT_KEYBOARD_WORK", Path.home() / "blurt-keyboard-training-work"))
OLD = ROOT / "notebook"
SOURCE = ROOT / "ite"
MODEL = Path(sys.argv[1]).resolve()
HERE = MODEL / "edit"
HERE.mkdir(exist_ok=True)
SHIPPED = repo / "App/BlurtiOS/BlurtKeyboard/NextWord"
WORDS = (SHIPPED / "words.txt").read_text().splitlines()
VOCAB = set(WORDS)
INDEX = {w: i for i, w in enumerate(WORDS)}
swift = repo / "App/BlurtiOS/BlurtiOSCore"
files = [
    swift / (n + ".swift")
    for n in (
        "NextWordCPU",
        "AttentionBlock",
        "WordNormalization",
        "PackedTransformer",
        "EditFeatures",
        "EditVerifier",
    )
]
MEASURE = 'import Foundation\n\nlet model = try NextWordCPU(folder: URL(fileURLWithPath: CommandLine.arguments[1]))\n  let data = try String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8)\n  var out = ""\n  for line in data.split(separator: "\\n") {\n    let c = line.split(separator: "\\t").map(String.init)\n    guard c.count == 3, let p = model.predict(c[0])\n    else {\n      out += "missing\\n"\n      continue\n    }\n    out += "\\(p.score(c[1]) ?? .nan)\\t\\(p.score(c[2]) ?? .nan)\\n"\n  }\n  try out.write(toFile: CommandLine.arguments[3], atomically: true, encoding: .utf8)\n'
RANK = 'import Foundation\n\nlet model = try NextWordCPU(folder: URL(fileURLWithPath: CommandLine.arguments[1]))\nvar times:[UInt64]=[]\nlet values = try String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8)\nvar output=""\nfor line in values.split(separator:"\\n") {\n    let row=line.split(separator:"\\t",omittingEmptySubsequences:false).map(String.init)\n    let p=model.predict(row[0])\n    let t=DispatchTime.now().uptimeNanoseconds\n    let y=model.editScore(after:row[0],typed:row[1],proposed:row[2],following:row[3],prediction:p)\n    times.append(DispatchTime.now().uptimeNanoseconds-t)\n    output+="\\(y)\\n"\n}\ntry output.write(toFile:CommandLine.arguments[3],atomically:true,encoding:.utf8)\ntimes.sort()\nprint(times.count, times[times.count/2], times[times.count*95/100])\n'


def build(source, dest):
    tools = ROOT / "tools"
    tools.mkdir(exist_ok=True)
    if (tools / dest).exists():
        return tools / dest
    (tools / (dest + ".swift")).write_text(source)
    main = tools / dest / "main.swift"
    main.parent.mkdir()
    main.write_text(source)
    subprocess.run(
        [
            "swiftc",
            "-O",
            "-whole-module-optimization",
            "-swift-version",
            "6",
            "-Xcc",
            "-DACCELERATE_NEW_LAPACK",
            *files,
            main,
            "-o",
            tools / (dest + ".bin"),
        ],
        check=True,
    )
    main.unlink()
    main.parent.rmdir()
    (tools / (dest + ".bin")).rename(tools / dest)
    return tools / dest


def records(member):
    with (SOURCE / member).open(encoding="utf-8-sig", newline="") as fp:
        yield from csv.DictReader(fp)


@lru_cache(None)
def split(key):
    p = int.from_bytes(hashlib.sha256(key.encode()).digest()[:4], "big") % 100
    return "train" if p < 60 else "dev" if p < 80 else "test"


def read_events():
    index = {}
    for r in records("processed2020/english/test_sections_labeled.csv"):
        sid, uid = r["SENTENCE_ID"], r["PARTICIPANT_ID"]
        if uid and sid and split("user/" + uid) == split("prompt/" + sid):
            index[r["TEST_SECTION_ID"]] = sid, uid
    stats: Counter[str] = Counter()
    groups = defaultdict(list)
    for r in records("ITE_words/ac_words_en.csv"):
        stats["all"] += 1
        t, a, o = (r[k].strip().casefold() for k in ("TYPED_WORD", "AC_WORD", "ORIGINAL_WORD"))
        if t == a or not all(re.fullmatch("[a-z]+", x) for x in (t, a, o)):
            continue
        stats["letter-only changes"] += 1
        if o not in (t, a):
            continue
        stats["restore" if a == o else "unwanted"] += 1
        user = index.get(r["TEST_SECTION_ID"])
        if not user or user[0] != r["SENTENCE_ID"]:
            continue
        # Recorded changes to or from a word outside the vocabulary form their own
        # group. The original task keeps only pairs of known words.
        known = (t in VOCAB) + 2 * (a in VOCAB)
        if known == 0:
            continue
        kind = {3: "phone", 2: "typo", 1: "rare"}[known]
        words = r["CURRENT_INPUT"].casefold().split()
        if len(words) < 2 or words[-1] != t:
            continue
        context = " ".join(words[:-1])[-192:] + " "
        if not re.fullmatch("[a-z '.,!?-]+", context) or not re.search("[a-z]", context):
            continue
        sid, uid = user
        groups[split("prompt/" + sid)].append((sid, uid, context, t, a, a == o, kind))
    print(dict(stats))
    for name, rows in sorted(groups.items()):
        print(
            name,
            len(rows),
            "people",
            len({x[1] for x in rows}),
            "prompts",
            len({x[0] for x in rows}),
            Counter((x[6], x[5]) for x in rows),
        )
    return groups


POS = {
    c: (i + offset, j)
    for j, (keys, offset) in enumerate([("qwertyuiop", 0), ("asdfghjkl", 0.25), ("zxcvbnm", 0.75)])
    for i, c in enumerate(keys)
}
ADJ = {c: [d for d in POS if c != d and math.dist(POS[c], POS[d]) <= 1.32] for c in POS}


def words(text):
    return re.findall("[a-z]+(?:'[a-z]+)?", text.lower().replace("’", "'"))


@lru_cache(None)
def near(w):
    return [
        k for i, c in enumerate(w) for d in ADJ.get(c, ()) if (k := w[:i] + d + w[i + 1 :]) in VOCAB
    ]


def simulated(line, rng):
    ws = words(line)
    if len(ws) < 3:
        return
    picks = [i for i, w in enumerate(ws) if w in VOCAB and near(w) and len(w) > 1]

    def add(i, count, bad, kind):
        good = " ".join(ws[i : i + count])
        prefix = " ".join(ws[:i]) + " "
        right = " ".join(ws[i + count : i + count + 2])
        yield prefix, bad, good, right, True, kind
        yield prefix, good, bad, right, False, kind

    if picks:
        i = rng.choice(picks)
        yield from add(i, 1, rng.choice(near(ws[i])), "adjacent")
    i = rng.randrange(len(ws) - 1)
    if rng.random() < 0.5:
        i = max(0, min(i, len(ws) - 3))
        n = rng.choice([2, 2, 2, 3])
        pair = "".join(ws[i : i + n])
        if n == 2 and len(pair) > 3 and rng.random() < 0.5:
            cut = len(ws[i]) + rng.choice([-1, 1])
            if 0 < cut < len(pair):
                yield from add(i, n, pair[:cut] + " " + pair[cut:], "shift")
                return
        yield from add(i, n, pair, "join")
    elif len(ws[i]) >= 4:
        cut = rng.randrange(1, len(ws[i]))
        yield from add(i, 1, ws[i][:cut] + " " + ws[i][cut:], "split")


def dataset():
    sets = read_events()
    folds = {
        name: [(c, t, a, "", fix, kind) for _, _, c, t, a, fix, kind in rows]
        for name, rows in sets.items()
    }
    rng = random.Random(2837)
    prompts = set()
    for row in records("processed2020/english/sentences.csv"):
        sentence = row["SENTENCE"]
        prompts.add(" ".join(words(sentence)))
        name = split("prompt/" + row["SENTENCE_ID"])
        folds[name].extend(simulated(sentence, rng))
    ids = {r[0] for r in csv.reader((ROOT / "train.csv").read_text().splitlines())}
    seen = prompts.copy()
    extra = []
    for chat in json.loads((ROOT / "tm.json").read_text()):
        if chat["conversation_id"] not in ids:
            continue
        for u in chat["utterances"]:
            if u["speaker"] != "USER" or re.search(r"\d|@|https?:", u["text"]):
                continue
            line = " ".join(words(u["text"]))
            if line in seen or len(line) > 150:
                continue
            seen.add(line)
            extra.extend(simulated(line, rng))
    rng.shuffle(extra)
    folds["train"].extend(extra[:36000])
    chat = np.load(OLD / "byu.npy")
    extra = []
    for row in chat[:26000]:
        if min(row[row >= 0]) == 0:
            continue
        line = " ".join(WORDS[i] for i in row if i >= 0)
        if line in seen:
            continue
        seen.add(line)
        extra.extend(simulated(line, rng))
    rng.shuffle(extra)
    folds["train"].extend(extra[:32000])
    return folds


def key(row):
    prefix, t, a, *_ = row
    x, y = t.split()[0], a.split()[0]
    if not prefix.strip() or x == y:
        return None
    return (prefix, x, y)


def scores(allrows):
    keys = dict.fromkeys(k for r in allrows if (k := key(r)) is not None)
    tool = build(MEASURE, "measure3")
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp) / "model"
        folder.mkdir()
        for f in ("words.txt", "nextword.safetensors"):
            (folder / f).write_bytes((SHIPPED / f if f == "words.txt" else MODEL / f).read_bytes())
        src, dest = Path(tmp) / "src", Path(tmp) / "dest"
        src.write_text("".join("\t".join(k) + "\n" for k in keys))
        subprocess.run([tool, folder, src, dest], check=True)
        return {
            k: tuple(map(float, s.split()))
            for k, s in zip(keys, dest.read_text().splitlines(), strict=True)
            if s != "missing"
        }


def ids(s, n, left=False):
    v = [INDEX.get(w, 0) for w in words(s)]
    return ([0] * n + v)[-n:] if left else (v + [0] * n)[:n]


def stats(s):
    ws = s.split()
    ranks = [INDEX.get(w, 0) for w in ws]
    return [
        len(s) / 8,
        len(ws) / 3,
        sum(i == 0 for i in ranks) / len(ws),
        min(map(len, ws)) / 5,
        sum(math.log(i or 60000) for i in ranks) / len(ws) / 8,
    ]


def swap(t, a):
    """The signed log rank ratio for one adjacent transposition, as in EditFeatures.swift."""
    x, y = INDEX.get(t, 0), INDEX.get(a, 0)
    lo, hi = min(x, y), max(x, y)
    if not (1 <= lo < 5000 and hi > max(250, 3 * lo) and len(t) >= 3 and len(t) == len(a)):
        return 0.0
    if not (t.isalpha() and a.isalpha()):
        return 0.0
    c = 0
    while c < len(t) and t[c] == a[c]:
        c += 1
    u, v = t[c:], a[c:]
    if len(u) < 2 or u[:2][::-1] != v[:2] or u[2:] != v[2:]:
        return 0.0
    return min(1.0, max(-1.0, math.log(x / y) / 8))


def shape(t, a):
    """Which single edit, if any, turns the typed text into the proposal."""
    p = 0
    while p < min(len(t), len(a)) and t[p] == a[p]:
        p += 1
    q = 0
    while q < min(len(t), len(a)) - p and t[len(t) - 1 - q] == a[len(a) - 1 - q]:
        q += 1
    x, y = t[p : len(t) - q], a[p : len(a) - q]
    return [
        float(len(x) == 1 and len(y) == 1),
        float(len(x) == 1 and len(y) == 0),
        float(len(x) == 0 and len(y) == 1),
        float(len(x) == 2 and len(y) == 2 and x[::-1] == y),
        min(4, max(len(x), len(y))) / 4,
    ]


def encode(row, sc):
    prefix, t, a, right, *_ = row
    tok = ids(prefix, 4, True) + ids(t, 3) + ids(a, 3) + ids(right, 2)
    x, y = sc if sc else (math.nan, math.nan)
    both = not (math.isnan(x) or math.isnan(y))
    known = not math.isnan(y)
    # The proposed word's score is useful even when the typed word is not a word.
    late = [float(known), y / 8 if known else 0.0, float(known and y == 0)]
    x, y = (x, y) if both else (0.0, 0.0)
    d = [(b, c) for b, c in zip(t, a, strict=False) if b != c]
    f = [
        x / 8,
        y / 8,
        (y - x) / 5,
        float(both),
        int(x == 0 and both),
        int(y == 0 and both),
        len(t) == len(a),
        len(d) == 1 and len(t) == len(a) and d[0][1] in ADJ.get(d[0][0], ()),
        t.replace(" ", "") == a.replace(" ", ""),
        t[0] == a[0],
        t[-1] == a[-1],
        bool(right),
    ]
    return tok, f + stats(t) + stats(a) + [swap(t, a)] + late + shape(t, a)


def arrays(rows, values):
    tok, feat = zip(*(encode(r, values.get(key(r))) for r in rows), strict=True)
    return dict(
        ids=np.array(tok, np.int32),
        features=np.array(feat, np.float32),
        label=np.array([r[4] for r in rows], np.float32),
        source=np.array([r[5] for r in rows]),
    )


def examples():
    rng = random.Random(9037)
    lines = np.load(OLD / "more.npy", mmap_mode="r")
    extra = []
    for row in lines[:65000]:
        w = [WORDS[i] for i in row if i > 0]
        if len(w) < 3:
            continue
        mode = rng.randrange(4)
        if mode == 0:
            picks = [i for i, x in enumerate(w) if "'" in x and len(x) >= 3]
            if not picks:
                continue
            i = rng.choice(picks)
            bad = w[i].replace("'", "")
        elif mode == 1:
            picks = [i for i, x in enumerate(w) if len(x) > 1 and near(x)]
            if not picks:
                continue
            i = rng.choice(picks)
            bad = rng.choice(near(w[i]))
        elif mode == 2:
            i = rng.randrange(len(w) - 1)
            if any("'" in x for x in w[i : i + 2]):
                continue
            bad = w[i] + rng.choice("vb") + w[i + 1]
            w[i : i + 2] = [" ".join(w[i : i + 2])]
        else:
            i = rng.randrange(len(w))
            x = w[i]
            if len(x) < 3 or "'" in x:
                continue
            j = rng.randrange(0, len(x) - 1)
            bad = rng.choice(
                [
                    x[:j] + x[j + 1 :],
                    x[:j] + x[j + 1] + x[j] + x[j + 2 :],
                    x[:j] + rng.choice(ADJ[x[j]]) + x[j + 1 :],
                    x[:j] + x[j] + x[j:],
                ]
            )
            if bad == x:
                continue
        left = " ".join(w[:i]) + " "
        right = " ".join(w[i + 1 : i + 2]) if rng.random() < 0.7 else ""
        extra.append((left, bad, w[i], right, True, "extra"))
        extra.append((left, w[i], bad, right, False, "extra"))
    rng.shuffle(extra)
    return extra[:44000]


def context_rows():
    rng = random.Random(617)
    rows = []
    pairs = defaultdict(set)
    for w in WORDS:
        if "'" in w and w.replace("'", "") in INDEX:
            base = w.replace("'", "")
            pairs[base].add(w)
            pairs[w].add(base)
    for i, w in enumerate(WORDS):
        if i < 1000 and 2 <= len(w) <= 5:
            for k in near(w):
                if INDEX[k] < 2000:
                    pairs[w].add(k)
                    pairs[k].add(w)
    counts: Counter[tuple[str, str]] = Counter()
    for row in np.load(OLD / "byu.npy"):
        ws = [WORDS[x] for x in row if x > 0]
        for i, w in enumerate(ws[:-1]):
            if w not in pairs:
                continue
            for bad in sorted(pairs[w]):
                if counts[w, bad] >= (280 if "'" in w + bad else 60):
                    continue
                counts[w, bad] += 1
                left = " ".join(ws[:i]) + " "
                right = ws[i + 1]
                rows.append((left, w, bad, right, False, "context"))
                rows.append((left, bad, w, right, True, "context"))
    rng.shuffle(rows)
    return rows[:25000]


def swap_rows():
    rng = random.Random(8226)
    pairs = []
    for w in WORDS[1:5000]:
        if "'" in w or len(w) < 3:
            continue
        for j in range(len(w) - 1):
            bad = w[:j] + w[j + 1] + w[j] + w[j + 2 :]
            if bad in INDEX and INDEX[bad] > max(250, INDEX[w] * 3):
                pairs.append((w, bad))
    rows = []
    for _ in range(4800):
        w, bad = rng.choice(pairs)
        prefix = " ".join(rng.sample(WORDS[1:3000], rng.randint(0, 4))) + " "
        rows.append((prefix, bad, w, "", True, "swap"))
        rows.append((prefix, w, bad, "", False, "swap"))
    return rows


LETTERS = "abcdefghijklmnopqrstuvwxyz"


@lru_cache(None)
def edits(t):
    """Vocabulary words one insertion, deletion, substitution or transposition from t."""
    out = set()
    for i in range(len(t) + 1):
        a, b = t[:i], t[i:]
        if b:
            out.add(a + b[1:])
            out.update(a + c + b[1:] for c in LETTERS)
        if len(b) > 1:
            out.add(a + b[1] + b[0] + b[2:])
        out.update(a + c + b for c in LETTERS)
    out.discard(t)
    return sorted((w for w in out if w in VOCAB), key=INDEX.__getitem__)


def wrong(rows, rng):
    """Pair each recorded non-word typo with a different nearby word, to reject."""
    out = []
    for prefix, t, a, right, fix, kind in rows:
        if kind != "typo" or not fix:
            continue
        options = [w for w in edits(t) if w != a]
        if not options:
            continue
        weights = [1 / (INDEX[w] + 50) for w in options]
        out.append((prefix, t, rng.choices(options, weights)[0], right, False, "wrong"))
    return out


def prep():
    folds = dataset()
    rng = random.Random(4471)
    for name in ("train", "dev", "test"):
        folds[name] += wrong(folds[name], rng)
        # Recorded events always follow a word. A field's first word has no context.
        folds[name] += [
            ("", t, a, right, fix, "opening")
            for _, t, a, right, fix, kind in folds[name]
            if kind in ("typo", "wrong") and rng.random() < 0.15
        ]
    folds["train"] += examples()
    folds["train"] += context_rows()
    # Joins, splits, apostrophes and real-word slips also happen in a field's first word.
    for name in ("train", "dev", "test"):
        folds[name] += [
            ("", t, a, right, fix, "start")
            for _, t, a, right, fix, kind in folds[name]
            if kind in ("adjacent", "join", "split", "shift", "extra", "context")
            and rng.random() < 0.12
        ]
    swaps = swap_rows()
    held = [max(INDEX[r[1]], INDEX[r[2]]) % 7 == 0 for r in swaps]
    folds["train"] += [r for r, h in zip(swaps, held, strict=True) if not h]
    folds["dev"] += [r for r, h in zip(swaps, held, strict=True) if h]
    for name, items in folds.items():
        print(name, Counter(item[-1] for item in items))
        np.savez(HERE / (name + ".npz"), **arrays(items, scores(items)))
        (HERE / (name + ".tsv")).write_text("".join("\t".join(r[:4]) + "\n" for r in items))


def embeddings():
    """The packed next-word model's word vectors, as the keyboard expands and scales them."""
    table = unpack(MODEL / "nextword.safetensors")["embedding.weight"].clone()
    table[0] = 0
    return table * 4


class EditConfig(PretrainedConfig):
    model_type = "blurt-edit-verifier"

    def __init__(self, vocab_size=16384, hidden_size=128, features=31, length=13, drop=0.2, **kw):
        super().__init__(**kw)
        self.vocab_size = vocab_size
        self.hidden_size = hidden_size
        self.features = features
        self.length = length
        self.drop = drop


class Block(nn.Module):
    def __init__(self, config):
        super().__init__()
        width = config.hidden_size
        self.length = config.length
        self.norm = nn.LayerNorm(width)
        self.qkv = nn.Linear(width, 3 * width, bias=False)
        self.out = nn.Linear(width, width, bias=False)
        self.ff = nn.Sequential(
            nn.LayerNorm(width),
            nn.Linear(width, 3 * width, bias=False),
            nn.ReLU(),
            nn.Linear(3 * width, width, bias=False),
        )
        self.drop = nn.Dropout(config.drop)

    def forward(self, x):
        n, width = self.length, x.shape[-1]
        q, k, v = self.qkv(self.norm(x)).reshape(-1, n, 3, 4, 32).permute(2, 0, 3, 1, 4).unbind(0)
        probs = torch.softmax((q @ k.transpose(-2, -1)) * (32**-0.5), dim=-1)
        x = x + self.drop(self.out((probs @ v).transpose(1, 2).reshape(-1, n, width)))
        return x + self.drop(self.ff(x))


class EditModel(PreTrainedModel):
    """Reads the feature vector as a first token, then four words before the edit,
    the typed and proposed words, and two words after. Returns one logit: make the edit."""

    config_class = EditConfig

    def __init__(self, config):
        super().__init__(config)
        width = config.hidden_size
        # The next-word model's word vectors, copied in before training and never updated.
        self.words = nn.Embedding(config.vocab_size, width, padding_idx=0)
        self.words.weight.requires_grad_(False)
        self.project = nn.Dropout(config.drop)
        self.dense = nn.Linear(config.features, width, bias=False)
        self.position = nn.Parameter(torch.randn(1, config.length, width) * 0.45)
        self.layers = nn.Sequential(*(Block(config) for _ in range(4)))
        self.readout = nn.Sequential(nn.LayerNorm(width), nn.Linear(width, 1))
        self.post_init()

    def _init_weights(self, module):
        """Keep PyTorch's own starting weights, which the shipped verifier was trained from."""

    def forward(self, input_ids, features, labels=None, weight=None, **_):
        ctx = self.project(self.words(input_ids))
        x = torch.cat([self.dense(features).unsqueeze(1), ctx], dim=1) + self.position
        logits = self.readout(self.layers(x)[:, 0, :]).flatten()
        loss = None
        if labels is not None:
            each = nn.functional.binary_cross_entropy_with_logits(logits, labels, reduction="none")
            loss = (each * weight).mean()
        return SequenceClassifierOutput(loss=loss, logits=logits)


GROUPS = (
    "phone",
    "typo",
    "wrong",
    "rare",
    "opening",
    "start",
    "adjacent",
    "shift",
    "join",
    "split",
    "swap",
)


def auc(score, label):
    order = np.argsort(score, kind="stable")
    ranks = np.empty(len(score))
    ranks[order] = np.arange(1, len(score) + 1)
    pos = label > 0
    n1, n0 = pos.sum(), (~pos).sum()
    return (ranks[pos].sum() - n1 * (n1 + 1) / 2) / max(1, n1 * n0)


def report(logits, z, cuts=(0.30, 3.35)):
    out = {}
    for g in GROUPS:
        m = z["source"] == g
        if not m.any():
            continue
        y = z["label"][m] > 0
        s = logits[m]
        row = [round(float(auc(s, y)), 4)]
        for c in cuts:
            row += [round(float((s[y] >= c).mean()), 4), round(float((s[~y] < c).mean()), 4)]
        out[g] = row
    return out


if __name__ == "__main__":
    if sys.argv[2] == "prep":
        prep()


def load(fold, opts):
    """One fold as a dataset, with the weight each example carries in the loss."""
    z = np.load(HERE / (fold + ".npz"))
    src, target = z["source"], z["label"]
    weights = np.ones_like(target) * 0.28
    weights[src == "extra"] = 0.08
    weights[src == "context"] = 0.36
    phone = src == "phone"
    for flag in (0, 1):
        mask = phone & (target == flag)
        weights[mask] = phone.sum() / (2 * mask.sum())
    weights[src == "typo"] = np.where(target[src == "typo"] > 0, opts.get("typo", 0.1), 1.0)
    weights[src == "wrong"] = opts.get("wrong", 0.15)
    weights[src == "rare"] = 0.5
    weights[src == "opening"] = 0.15
    columns = {
        "input_ids": z["ids"],
        "features": z["features"],
        "labels": target,
        "weight": weights,
    }
    return Dataset.from_dict(columns).with_format("torch"), {k: z[k] for k in z.files}


def predict(model, data):
    model.eval()
    out = []
    with torch.no_grad():
        for at in range(0, len(data), 2048):
            rows = data[at : at + 2048]
            ids, features = rows["input_ids"].to(model.device), rows["features"].to(model.device)
            out.append(model(ids, features).logits.cpu())
    return torch.cat(out).numpy()


def summary(logits, z):
    out = report(logits, z)
    m = np.isin(z["source"], ["typo", "wrong"])
    if m.any():
        out["candidate"] = [round(float(auc(logits[m], z["label"][m])), 4)]
    return out


class EditTrainer(Trainer):
    """Keeps a running average of the weights, scores that average after every
    epoch, and saves it whenever the ranking of the three hardest groups improves."""

    decay = 0.0
    folds: dict = {}
    best = float("inf")

    def training_step(self, *args, **kwargs):
        loss = super().training_step(*args, **kwargs)
        if self.decay:
            if not hasattr(self, "average"):
                self.average = {k: v.detach().clone() for k, v in self.model.state_dict().items()}
            n = self.state.global_step + 1
            rate = min(self.decay, (1 + n) / (10 + n))
            with torch.no_grad():
                for k, v in self.model.state_dict().items():
                    self.average[k].mul_(rate).add_(v.detach(), alpha=1 - rate)
        return loss

    def evaluate(self, *_, **__):
        live = {k: v.detach().clone() for k, v in self.model.state_dict().items()}
        if self.decay:
            self.model.load_state_dict(self.average)
        scores = summary(predict(self.model, self.eval_dataset), self.folds["dev"])
        metric = -sum(scores[k][0] for k in ("phone", "candidate", "adjacent") if k in scores)
        if metric < self.best:
            self.best = metric
            self.model.save_pretrained(Path(self.args.output_dir))
        self.model.load_state_dict(live)
        metrics = {"eval_select": metric, **{f"eval_{k}": r[0] for k, r in scores.items()}}
        self.log(metrics)
        self.callback_handler.on_evaluate(self.args, self.state, self.control, metrics)
        return metrics


def train(tag, **opts):
    torch.manual_seed(opts.get("seed", 9047))
    train_data, _ = load("train", opts)
    dev_data, dev = load("dev", opts)
    model = EditModel(
        EditConfig(features=len(train_data[0]["features"]), drop=opts.get("drop", 0.2))
    )
    model.words.weight.data.copy_(embeddings())
    epochs, batch, peak = opts.get("epochs", 5), opts.get("batch", 256), opts.get("lr", 0.00012)
    steps = epochs * math.ceil(len(train_data) / batch)
    optimizer = torch.optim.AdamW(model.parameters(), lr=peak, weight_decay=opts.get("wd", 0.03))

    def rate(n):
        return min(1, (n + 1) / 200) * (0.05 + 0.95 * math.cos(n / steps * math.pi / 2) ** 2)

    trainer = EditTrainer(
        model=model,
        args=TrainingArguments(
            output_dir=str(HERE / tag),
            num_train_epochs=epochs,
            per_device_train_batch_size=batch,
            max_grad_norm=1.0,
            seed=opts.get("seed", 9047),
            logging_steps=1000,
            eval_strategy="epoch",
            save_strategy="no",
            report_to="none",
        ),
        train_dataset=train_data,
        eval_dataset=dev_data,
        optimizers=(optimizer, LambdaLR(optimizer, rate)),
    )
    trainer.decay = opts.get("ema", 0)
    trainer.folds = {"dev": dev}
    trainer.train()
    return trainer.best


def score_fold(tag, fold, opts=None):
    device = "mps" if torch.backends.mps.is_available() else "cpu"
    model = EditModel.from_pretrained(HERE / tag).to(device)
    data, z = load(fold, opts or {})
    return predict(model, data), z


if __name__ == "__main__":
    if sys.argv[2] == "train":
        tag = sys.argv[3]
        opts = json.loads(sys.argv[4]) if len(sys.argv) > 4 else {}
        train(tag, **opts)
        for fold in ("dev", "test"):
            logits, z = score_fold(tag, fold)
            print(tag, fold, summary(logits, z), flush=True)


def export(tag, lo, hi):
    """Pack the verifier. Map the two development cutoffs onto the keyboard's 0.30 and 3.35."""
    gain = (3.35 - 0.30) / (hi - lo)
    shift = 0.30 - gain * lo
    table: dict[str, dict] = {
        "__metadata__": {"architecture": "blurt-edit-v4", "bits": "5", "context": "13"}
    }
    payload = bytearray()

    def put(key, t, dtype="F16"):
        arr = t.astype("<f2" if dtype == "F16" else "<u4")
        offset = len(payload)
        payload.extend(arr.tobytes())
        table[key] = {"dtype": dtype, "shape": arr.shape, "data_offsets": [offset, len(payload)]}

    for key, tensor in EditModel.from_pretrained(HERE / tag).state_dict().items():
        if key.startswith("words."):
            continue
        t = tensor.numpy()
        if key == "readout.1.weight":
            t = t * gain
        if key == "readout.1.bias":
            t = t * gain + shift
        if key.startswith("layers."):
            key = (
                key.replace("layers.", "blocks.")
                .replace(".norm.", ".ln1.")
                .replace(".ff.0.", ".ln2.")
                .replace(".ff.1.", ".up.")
                .replace(".ff.3.", ".down.")
                .replace(".out.", ".mix.")
            )
        if key.startswith("blocks.") and t.ndim == 2:
            q, sc, b = quantize(t, 5)
            put(key, q, "U32")
            put(key + ".scales", sc)
            put(key + ".biases", b)
        else:
            put(key, t.flatten())
    head = json.dumps(table, separators=(",", ":")).encode()
    head += b" " * (-len(head) % 8)
    data = len(head).to_bytes(8, "little") + head + payload
    (MODEL / "edit.safetensors").write_bytes(data)
    print("bytes", len(data), "gain", round(gain, 4), "shift", round(shift, 4))


def swift_logits(fold):
    tool = build(RANK, "rank")
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp) / "model"
        folder.mkdir()
        (folder / "words.txt").write_bytes((SHIPPED / "words.txt").read_bytes())
        for f in ("nextword.safetensors", "edit.safetensors"):
            (folder / f).write_bytes((MODEL / f).read_bytes())
        out = Path(tmp) / "logits"
        r = subprocess.run(
            [tool, folder, HERE / (fold + ".tsv"), out], check=True, capture_output=True, text=True
        )
        print("swift timing count p50 p95 ns", r.stdout.strip())
        return np.loadtxt(out)


def pick(tag, recall, keep):
    """The low cutoff keeps `recall` of recorded non-word fixes. The high one keeps `keep` of known words."""
    logits, z = score_fold(tag, "dev")
    y = z["label"] > 0
    lo = float(np.quantile(logits[(z["source"] == "typo") & y], 1 - recall))
    hi = float(np.quantile(logits[(z["source"] == "phone") & ~y], keep))
    return lo, hi


if __name__ == "__main__":
    if sys.argv[2] == "export":
        tag = sys.argv[3]
        if len(sys.argv) > 6 and sys.argv[6] == "raw":
            lo, hi = float(sys.argv[4]), float(sys.argv[5])
        else:
            lo, hi = pick(tag, float(sys.argv[4]), float(sys.argv[5]))
        print("cutoffs", lo, hi)
        export(tag, lo, hi)
        for fold in ("dev", "test"):
            z = dict(np.load(HERE / (fold + ".npz")))
            s = swift_logits(fold)
            t, _ = score_fold(tag, fold)
            gain = (3.35 - 0.30) / (hi - lo)
            print(
                fold, "max |swift - torch|", float(np.abs(s - (t * gain + 0.30 - gain * lo)).max())
            )
            print(fold, summary(s, z))
