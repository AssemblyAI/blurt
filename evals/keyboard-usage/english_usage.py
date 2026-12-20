# /// script
# requires-python = ">=3.11"
# dependencies = ["pyarrow==20.0.0"]
# ///
"""Compile ranked English continuations and word frequencies from SODA training data."""

import hashlib
import math
import re
import sys
from collections import Counter, defaultdict
from collections.abc import Iterable, Iterator
from pathlib import Path
from typing import Any

SOURCE = "b21314575fdc4cbf9fc74f7af4854d55fba8cc9ba72f2f3791ae2df8b23032c4"
CREDIT = (
    "# Derived from SODA (Kim et al., 2023), English training split. "
    "https://huggingface.co/datasets/allenai/soda CC BY 4.0 https://creativecommons.org/licenses/by/4.0/"
)
WORD = re.compile("[a-zA-Z]+(?:'[a-zA-Z]+)?")


def tokens(row: dict[str, Any]) -> Iterator[list[str]]:
    names = {row[k] for k in ("PersonX", "PersonY", "PersonZ")}
    for sentence in [row["narrative"], *row["dialogue"][:5]]:
        yield ["@" if word in names else word for word in WORD.findall(sentence.replace("’", "'"))]


def compile_usage(rows: Iterable[dict[str, Any]]) -> Iterator[str]:
    counts: Counter[str] = Counter()
    capitals: Counter[str] = Counter()
    pairs: defaultdict[str, Counter[str]] = defaultdict(Counter)
    triples: defaultdict[str, Counter[str]] = defaultdict(Counter)
    for i, row in enumerate(rows):
        for tokens_in_sentence in tokens(row):
            capitals.update(w.lower() for w in tokens_in_sentence if w[0].isupper())
            words = [w.lower() for w in tokens_in_sentence]
            counts.update(words)
            for left, right in zip(words, words[1:], strict=False):
                pairs[left][right] += 1
            for a, b, c in zip(words, words[1:], words[2:], strict=False):
                key = f"{a} {b}"
                # Bound training memory by retaining recurring contexts after a short warm-up.
                if i < 8000 or key in triples:
                    triples[key][c] += 1
        if i == 9999:
            triples = defaultdict(Counter, {k: v for k, v in triples.items() if v.total() >= 7})
    yield CREDIT
    vocab = {word: n for word, n in counts.most_common() if n >= 60 and word != "@"}
    for word, n in vocab.items():
        display = word[:1].upper() + word[1:] if capitals[word] / n >= 0.95 else word
        yield f"{display} {round(4 * math.log2(n))}"
    # Use the word list order as a dictionary. Index zero stands for a name.
    ids = {word: str(n) for n, word in enumerate(["@", *vocab])}
    # Retain only ranks. Keep a shorter list for specific two-word contexts.
    for contexts, limit, minimum in [(pairs, 30, 12), (triples, 4, 4)]:
        for context, following in sorted(contexts.items()):
            if following.total() < 20 or any(
                word not in vocab and word != "@" for word in context.split()
            ):
                continue
            ranked = [w for w, n in following.most_common(limit) if w in vocab and n >= minimum]
            if ranked:
                key = " ".join(ids[word] for word in context.split())
                yield key + "\t" + " ".join(ids[word] for word in ranked)


def training(path: Path) -> Iterator[dict[str, Any]]:
    with path.open("rb") as handle:
        if hashlib.file_digest(handle, "sha256").hexdigest() != SOURCE:
            raise ValueError("Expected the pinned SODA train.parquet")
    import pyarrow.parquet as parquet  # type: ignore[import-not-found]

    columns = ["narrative", "dialogue", "PersonX", "PersonY", "PersonZ"]
    for chunk in parquet.ParquetFile(path).iter_batches(batch_size=2000, columns=columns):
        yield from chunk.to_pylist()


if __name__ == "__main__":
    from itertools import islice

    print("\n".join(compile_usage(islice(training(Path(sys.argv[1])), 80000))))
