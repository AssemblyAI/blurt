"""An opt-in cleanup search over conversation and authored dictation.

Keep the author's train, held-out and benchmark files separate. The public
voice/keyboard comparisons are external checks, never sources of corrections.
Only public training text is needed, no audio, private dictations or API keys.
"""

from __future__ import annotations

import hashlib
import json
import random
import re
import urllib.request
from pathlib import Path

import corpus

# Abhishek Barali, Dictation Cleanup Dataset, CC BY 4.0. Filtered locally.
REVISION = "a587a62960bc40b24c717c2524d03062c9208ffa"
ROOT = f"https://raw.githubusercontent.com/AbhishekBarali/dictation-cleanup-dataset/{REVISION}"
FILES = {
    "train-3337.jsonl": "044de2f7804fe9e0fa229a54ca5e3e77ac56763320c3130d6fab12b7e4706aa5",
    "heldout-374.jsonl": "cc478d515b2bea448f1e57d7efd4bf08196002384d238dbad225865ddc627cc4",
    "benchmark-123.jsonl": "145af060cebfd2c5c3c741ca399ae0c6a4415bc33288338486d434d9fc83667b",
}

# These labels reward composing a new message, fixing the speaker's grammar
# or guessing a different word from context. Blurt preserves the speaker's words.
OUT_OF_SCOPE = {"format_intent", "speaker_grammar", "wrong_word_right_transcription"}


def _read(name: str) -> str:
    path = corpus.cache_root() / "blurt-evals" / "barali" / REVISION / name
    if path.exists():
        data = path.read_bytes()
    else:
        with urllib.request.urlopen(f"{ROOT}/{name}", timeout=60) as response:
            data = response.read()
    if hashlib.sha256(data).hexdigest() != FILES[name]:
        raise ValueError(f"Unexpected content for {name}. Check the cached file at {path}")
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    return data.decode("utf-8")


def _authored(name: str, blocked: set[str]) -> list[corpus.Utterance]:
    # Spoken formatting and code can span lines. Keep interior whitespace.
    field = "output" if name == "train-3337.jsonl" else "expected"
    pairs = []
    for line in _read(name).splitlines():
        row = json.loads(line)
        text, target = row["input"].strip(), row[field].strip()
        if row["category"] in OUT_OF_SCOPE:
            blocked.update(_keys(text, target))
            continue
        pairs.append(corpus.Utterance(reference=target, disfluent=text, source="barali"))
    return pairs


def _keys(*texts: str) -> set[str]:
    # Compare both sides across splits. A training target may be another
    # example's unedited input. Keep punctuation meaningful in the real pairs.
    return {key for text in texts if (key := " ".join(re.findall(r"\w+", text.casefold())))}


def _reserved(path: str | None) -> set[str]:
    keys: set[str] = set()
    if path:
        with Path(path).open(encoding="utf-8") as handle:
            for line in handle:
                row = json.loads(line)
                keys.update(_keys(row["disfluent"], row["reference"]))
    return keys


def load(
    *, limit: int, seed: int, dev_size: float, test_size: float, reserve_jsonl: str | None
) -> tuple[corpus.Corpus, list[corpus.Utterance], list[corpus.Utterance], list[corpus.Utterance]]:
    """Build the three pools, with test taking precedence and no spillover.

    Draw whole pairs once. Reserve the entire published evaluation pools
    before sampling either one, even for a very small smoke run.
    """
    blocked = _reserved(reserve_jsonl)
    rng = random.Random(seed)

    def unique(rows: list[corpus.Utterance]) -> list[corpus.Utterance]:
        kept = []
        for row in rows:
            keys = _keys(row.disfluent, row.reference)
            # Short and silent examples don't support the cleanup metric.
            # Still protect both sides of every published evaluation pair.
            eligible = row.disfluent and len(row.reference.split()) >= corpus.MIN_WORDS
            if eligible and keys and keys.isdisjoint(blocked):
                kept.append(row)
            blocked.update(keys)
        rng.shuffle(kept)
        return kept

    test_pool = unique(_authored("benchmark-123.jsonl", blocked))
    dev_pool = unique(_authored("heldout-374.jsonl", blocked))
    test = test_pool[: corpus.slice_size(test_size, len(test_pool))]
    dev = dev_pool[: corpus.slice_size(dev_size, len(dev_pool))]
    authored = unique(_authored("train-3337.jsonl", blocked))[:limit]
    spoken = unique(list(corpus.load(source="nyra", limit=limit).utterances))
    train = authored + spoken
    rng.shuffle(train)
    if not (authored and spoken and dev and test):
        raise ValueError("The dictation mix needs both training sources and nonempty dev and test")
    detail = {
        "barali_revision": REVISION,
        "excluded_categories": sorted(OUT_OF_SCOPE),
        "nyra_train": len(spoken),
        "barali_train": len(authored),
        "training_targets_with_digits": sum(any(map(str.isdigit, u.reference)) for u in train),
        "training_unchanged": sum(u.disfluent == u.reference for u in train),
        "dev": len(dev),
        "test": len(test),
    }
    loaded = corpus.Corpus(utterances=tuple(train + dev + test), source="dictation", detail=detail)
    return loaded, train, dev, test
